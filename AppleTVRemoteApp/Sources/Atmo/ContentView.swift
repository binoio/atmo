import SwiftUI
import AppKit
import OSLog

struct ContentView: View {
    @EnvironmentObject private var viewModel: BridgeViewModel
    @Environment(\.openWindow) private var openWindow
    @State private var pinInput: String = ""
    @State private var columnVisibility: NavigationSplitViewVisibility = .all
    @FocusState private var isKeyboardFieldFocused: Bool
    // Prevent sending a SingleTap after we've already dispatched a Hold for Home.
    @State private var homeHoldTriggered = false
    // Disclosure group states
    @State private var pairedDevicesExpanded = true
    @State private var discoveredDevicesExpanded = true

    var body: some View {
        Group {
            if viewModel.isMiniMode {
                miniContent
            } else {
                VStack(spacing: 0) {
                    NavigationSplitView(columnVisibility: $columnVisibility) {
                        sidebarContent
                    } detail: {
                        detailContent
                    }
                    .toolbar {
    #if DEBUG
                        ToolbarItem(placement: .primaryAction) {
                            Toggle(
                                "Mock",
                                isOn: Binding(
                                    get: { viewModel.useMockBridge },
                                    set: { viewModel.useMockBridge = $0 }
                                )
                            )
                                .controlSize(.small)
                        }
    #endif
                    }

                    if viewModel.statusBarVisible {
                        statusBar
                    }
                }
                .frame(minWidth: columnVisibility == .detailOnly ? 400 : 680, minHeight: 460)
                .frame(maxWidth: columnVisibility == .detailOnly ? 792 : nil)
            }
        }
        .onOpenURL { url in
            self.handleIncomingURL(url)
        }
        .task {
            await viewModel.checkLocalNetworkPermission()
            await viewModel.refreshDevices()
        }
        .onChange(of: viewModel.useMockBridge) { _ in
            Task { await viewModel.refreshDevices() }
        }
        .onAppear {
            WindowTitleController.applyTitleToKeyWindow(deviceName: nil)
            // Initialize column visibility based on sidebarVisible
            columnVisibility = viewModel.sidebarVisible ? .all : .detailOnly
        }
        .onChange(of: viewModel.isMiniMode) { isMini in
            updateWindowForMiniMode(isMini)
        }
        .onChange(of: viewModel.sidebarVisible) { _, visible in
            let target: NavigationSplitViewVisibility = visible ? .all : .detailOnly
            if columnVisibility != target {
                columnVisibility = target
            }
        }
        .onChange(of: columnVisibility) { _, newVisibility in
            let isVisible = newVisibility != .detailOnly
            if viewModel.sidebarVisible != isVisible {
                viewModel.sidebarVisible = isVisible
            }
        }
        .onChange(of: viewModel.isKeyboardModeActive) { active in
            isKeyboardFieldFocused = active
        }
        .sheet(isPresented: $viewModel.showPinPrompt) {
            VStack(spacing: 16) {
                if let protocolName = viewModel.pendingPinProtocol {
                    Image(systemName: "lock.shield")
                        .resizable()
                        .scaledToFit()
                        .frame(width: 48, height: 48)
                        .foregroundStyle(Color.accentColor)

                    Text("Enter the PIN shown on your Apple TV")
                        .font(.headline)
                    Text(protocolName)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }

                if let message = viewModel.statusMessage {
                    Text(message)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }

                TextField("PIN", text: $pinInput)
                    .multilineTextAlignment(.center)
                    .textFieldStyle(RoundedBorderTextFieldStyle())
                    .frame(width: 200)
                    .padding(.top, 4)

                HStack(spacing: 12) {
                    Button("Cancel") {
                        viewModel.showPinPrompt = false
                        viewModel.pendingPinProtocol = nil
                        pinInput = ""
                    }
                    .buttonStyle(.bordered)

                    Button("Submit") {
                        let pin = pinInput.trimmingCharacters(in: .whitespacesAndNewlines)
                        viewModel.pairDevice(protocolName: viewModel.pendingPinProtocol ?? "", pin: pin)
                        if !pin.isEmpty {
                            pinInput = ""
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
                    .disabled(pinInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .padding(24)
            .frame(width: 320)
        }
    }

    private func handleIncomingURL(_ url: URL) {
        guard url.scheme == "atmo" else { return }
        
        let command = url.host?.lowercased()
        guard let command = command else { return }
        
        // Ensure we have devices loaded and a device selected
        Task {
            // If no devices loaded yet, refresh them
            if viewModel.devices.isEmpty {
                await viewModel.refreshDevices()
            }
            
            // If no device is selected but we have paired devices, select the first one
            if viewModel.selectedDevice == nil {
                if let firstPaired = viewModel.pairedDevices.first {
                    viewModel.selectDevice(firstPaired)
                } else if let firstDevice = viewModel.devices.first {
                    // If no paired devices but we have any devices, select the first one
                    // This allows URL commands to work even if credentials aren't loaded properly
                    viewModel.selectDevice(firstDevice)
                }
            }
            
            // Now execute the command
            executeCommandFromURL(command)
        }
    }
    
    private func executeCommandFromURL(_ command: String) {
        switch command {
        case "up":
            viewModel.sendCommand("up")
        case "down":
            viewModel.sendCommand("down")
        case "left":
            viewModel.sendCommand("left")
        case "right":
            viewModel.sendCommand("right")
        case "select":
            viewModel.sendCommand("select")
        case "menu":
            viewModel.sendCommand("menu")
        case "home":
            viewModel.sendCommand("home")
        case "playpause", "play_pause":
            viewModel.sendCommand("play_pause")
        case "volumeup", "volume_up":
            viewModel.sendCommand("volume_up")
        case "volumedown", "volume_down":
            viewModel.sendCommand("volume_down")
        case "poweron", "turnon":
            viewModel.togglePowerState()
        case "poweroff", "turnoff":
            viewModel.togglePowerState()
        case "powerstatus", "status":
            viewModel.requestPowerState()
        default:
            viewModel.statusMessage = "Unknown command: \(command)"
        }
    }

    private var sidebarContent: some View {
        List {
            if !viewModel.pairedDevices.isEmpty {
                DisclosureGroup(
                    isExpanded: $pairedDevicesExpanded,
                    content: {
                        ForEach(viewModel.pairedDevices) { device in
                            selectableRow(for: device)
                        }
                    },
                    label: {
                        Text("Paired Devices")
                            .accessibilityHeading(.h2)
                    }
                )
            }

            DisclosureGroup(
                isExpanded: $discoveredDevicesExpanded,
                content: {
                    ForEach(viewModel.unpairedDevices) { device in
                        selectableRow(for: device)
                    }
                },
                label: {
                    Text("Discovered Devices")
                        .accessibilityHeading(.h2)
                }
            )

            Section {
                if viewModel.isLoading {
                    HStack {
                        Spacer()
                        ProgressView()
                            .controlSize(.small)
                        Spacer()
                    }
                    .listRowInsets(EdgeInsets(top: 8, leading: 0, bottom: 8, trailing: 0))
                }

                Button {
                    Task { await viewModel.refreshDevices() }
                } label: {
                    Label("Refresh Device List", systemImage: "arrow.clockwise")
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .buttonStyle(.plain)
                .listRowInsets(EdgeInsets(top: 8, leading: 10, bottom: 8, trailing: 10))
            }
        }
        .listStyle(.sidebar)
        .frame(minWidth: 240)
        .refreshable {
            await viewModel.refreshDevices()
        }
    }

    private var detailContent: some View {
        ScrollView {
            VStack(spacing: 20) {
                permissionBanner
                keyboardPanel
                commandGrid
                powerPanel
            }
            .frame(maxWidth: 320)
            .padding()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    @ViewBuilder
    private var keyboardPanel: some View {
        if viewModel.isKeyboardModeActive {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    Image(systemName: "keyboard")
                        .foregroundStyle(Color.accentColor)
                    Text("Apple TV Keyboard")
                        .font(.headline)
                    if viewModel.keyboardFocusState == .focused {
                        Text("Active")
                            .font(.caption2.weight(.semibold))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Color.accentColor.opacity(0.18))
                            .foregroundStyle(Color.accentColor)
                            .clipShape(Capsule())
                    }
                    Spacer()
                    if viewModel.isKeyboardSyncing {
                        ProgressView()
                            .controlSize(.small)
                    }
                    Button {
                        viewModel.toggleManualKeyboardMode()
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Dismiss Keyboard Mode")
                }

                TextField(
                    "Type text for Apple TV…",
                    text: Binding(
                        get: { viewModel.keyboardText },
                        set: { viewModel.updateKeyboardText($0) }
                    )
                )
                .textFieldStyle(.roundedBorder)
                .focused($isKeyboardFieldFocused)
                .onSubmit {
                    Task { await viewModel.syncKeyboardTextNow() }
                }
                .accessibilityLabel("Apple TV Keyboard Input")

                HStack(spacing: 8) {
                    Button("Send") {
                        Task { await viewModel.syncKeyboardTextNow() }
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)

                    Button("Clear") {
                        viewModel.clearKeyboardText()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(viewModel.keyboardText.isEmpty)

                    Spacer()
                }
            }
            .padding(12)
            .background(Color.accentColor.opacity(0.08))
            .overlay(
                RoundedRectangle(cornerRadius: 10)
                    .stroke(Color.accentColor.opacity(0.45), lineWidth: 1)
            )
            .cornerRadius(10)
        }
    }

    private var miniContent: some View {
        VStack(spacing: 12) {
            if viewModel.isKeyboardModeActive {
                HStack(spacing: 4) {
                    TextField(
                        "Type…",
                        text: Binding(
                            get: { viewModel.keyboardText },
                            set: { viewModel.updateKeyboardText($0) }
                        )
                    )
                    .textFieldStyle(.roundedBorder)
                    .controlSize(.small)
                    .focused($isKeyboardFieldFocused)
                    .onSubmit {
                        Task { await viewModel.syncKeyboardTextNow() }
                    }

                    Button {
                        viewModel.toggleManualKeyboardMode()
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Dismiss Keyboard Mode")
                }
            }
            miniCommandGrid
            miniPowerPanel
        }
        .frame(maxWidth: 200, maxHeight: 300)
        .padding()
        .background(Color(nsColor: .windowBackgroundColor).opacity(0.9))
        .gesture(
            DragGesture()
                .onChanged { value in
                    // Handle window dragging
                    if let window = NSApplication.shared.keyWindow {
                        let currentLocation = window.frame.origin
                        let newOrigin = CGPoint(
                            x: currentLocation.x + value.translation.width,
                            y: currentLocation.y - value.translation.height
                        )
                        window.setFrameOrigin(newOrigin)
                    }
                }
        )
    }

    private func selectableRow(for device: BridgeDevice) -> some View {
        let isSelected = viewModel.selectedDevice?.id == device.id
        let isPaired = viewModel.pairedDeviceIDs.contains(device.id)
        let supportsCompanion = device.protocols.contains { $0.protocolName == "Companion" }

        return VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .center, spacing: 8) {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(alignment: .center, spacing: 6) {
                        Text(device.name)
                            .font(.headline)
                        if viewModel.showDevicePowerState, let powerState = device.powerState {
                            Image(systemName: powerState == .on ? "power" : "poweroff")
                                .foregroundStyle(powerState == .on ? .green : .secondary)
                                .font(.caption)
                        }
                    }
                    if viewModel.shouldShowDeviceAddresses {
                        Text(device.address)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer()

                if isSelected, supportsCompanion {
                    Button(action: {
                        viewModel.pairDevice(protocolName: "Companion")
                    }) {
                        Text(isPaired ? "Re-pair" : "Pair Device")
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .accessibilityLabel("\(isPaired ? "Re-pair" : "Pair") device \(device.name)")
                }
            }
        }
        .padding(.vertical, 8)
        .padding(.horizontal, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(highlightBackground(for: device))
        .overlay(highlightBorder(for: device))
        .cornerRadius(10)
        .contentShape(Rectangle())
        .onTapGesture {
            if isSelected {
                viewModel.selectDevice(nil)
            } else {
                viewModel.selectDevice(device)
            }
        }
        .listRowInsets(EdgeInsets(top: 6, leading: 8, bottom: 6, trailing: 8))
        .listRowBackground(Color.clear)
        .contextMenu {
            if viewModel.shouldShowDeviceAddresses {
                Text(device.address)
            }
        }
    }

    private func highlightBackground(for device: BridgeDevice) -> Color {
        viewModel.selectedDevice?.id == device.id ? Color.accentColor.opacity(0.15) : Color.clear
    }

    private func highlightBorder(for device: BridgeDevice) -> some View {
        RoundedRectangle(cornerRadius: 10)
            .stroke(viewModel.selectedDevice?.id == device.id ? Color.accentColor : Color.clear, lineWidth: 1.5)
    }

    private var commandGrid: some View {
        VStack(alignment: .center, spacing: 20) {
            Text("Remote")
                .font(.title2.weight(.semibold))
                .frame(maxWidth: .infinity, alignment: .center)

            // Directional pad
            VStack(spacing: 10) {
                remoteIconButton(
                    systemImage: "chevron.up",
                    accessibilityLabel: "Up",
                    help: "Up (⌃⌘↑)"
                ) {
                    viewModel.sendCommand("up")
                }

                HStack(spacing: 10) {
                    remoteIconButton(
                        systemImage: "chevron.left",
                        accessibilityLabel: "Left",
                        help: "Left (⌃⌘←)"
                    ) {
                        viewModel.sendCommand("left")
                    }

                    Button {
                        viewModel.sendCommand("select")
                    } label: {
                        Image(systemName: "circle.inset.filled")
                            .font(.system(size: 20, weight: .semibold))
                            .frame(width: 44, height: 44)
                    }
                    .buttonStyle(.borderedProminent)
                    .buttonBorderShape(.circle)
                    .accessibilityLabel("Select")
                    .help("Select (⌃⌘↩)")

                    remoteIconButton(
                        systemImage: "chevron.right",
                        accessibilityLabel: "Right",
                        help: "Right (⌃⌘→)"
                    ) {
                        viewModel.sendCommand("right")
                    }
                }

                remoteIconButton(
                    systemImage: "chevron.down",
                    accessibilityLabel: "Down",
                    help: "Down (⌃⌘↓)"
                ) {
                    viewModel.sendCommand("down")
                }
            }

            // Navigation & media controls
            HStack(spacing: 16) {
                remoteIconButton(
                    systemImage: "chevron.backward",
                    accessibilityLabel: "Back / Menu",
                    help: "Back / Menu (⌃⌘M)"
                ) {
                    viewModel.sendCommand("menu")
                }

                Button {
                    if homeHoldTriggered {
                        homeHoldTriggered = false
                    } else {
                        viewModel.sendCommand("home")
                    }
                } label: {
                    Image(systemName: "tv")
                        .font(.system(size: 18, weight: .medium))
                        .frame(width: 44, height: 44)
                }
                .buttonStyle(.bordered)
                .buttonBorderShape(.circle)
                .accessibilityLabel("Home")
                .help("Home (⌃⌘H) — Hold for Control Center")
                .simultaneousGesture(
                    LongPressGesture(minimumDuration: 0.55)
                        .onEnded { _ in
                            guard viewModel.areControlsEnabled else { return }
                            homeHoldTriggered = true
                            viewModel.sendCommand("home", action: "Hold")
                        }
                )

                remoteIconButton(
                    systemImage: "playpause.fill",
                    accessibilityLabel: "Play/Pause",
                    help: "Play/Pause (⌃⌘P)"
                ) {
                    viewModel.sendCommand("play_pause")
                }
            }

            // Volume & keyboard controls
            HStack(spacing: 16) {
                remoteIconButton(
                    systemImage: "speaker.minus.fill",
                    accessibilityLabel: "Volume Down",
                    help: "Volume Down (⌃⌘-)"
                ) {
                    viewModel.sendCommand("volume_down")
                }

                remoteIconButton(
                    systemImage: "speaker.plus.fill",
                    accessibilityLabel: "Volume Up",
                    help: "Volume Up (⌃⌘=)"
                ) {
                    viewModel.sendCommand("volume_up")
                }

                Group {
                    if viewModel.isKeyboardModeActive {
                        Button {
                            viewModel.toggleManualKeyboardMode()
                        } label: {
                            Image(systemName: "keyboard")
                                .font(.system(size: 18, weight: .medium))
                                .frame(width: 44, height: 44)
                        }
                        .buttonStyle(.borderedProminent)
                        .buttonBorderShape(.circle)
                    } else {
                        Button {
                            viewModel.toggleManualKeyboardMode()
                        } label: {
                            Image(systemName: "keyboard")
                                .font(.system(size: 18, weight: .medium))
                                .frame(width: 44, height: 44)
                        }
                        .buttonStyle(.bordered)
                        .buttonBorderShape(.circle)
                    }
                }
                .accessibilityLabel(viewModel.isKeyboardModeActive ? "Hide Keyboard Input" : "Keyboard Input")
                .help(viewModel.isKeyboardModeActive ? "Hide Keyboard Input (⌃⌘K)" : "Keyboard Input (⌃⌘K)")
            }
        }
        .controlSize(.large)
        .disabled(!viewModel.areControlsEnabled)
    }

    private func remoteIconButton(
        systemImage: String,
        accessibilityLabel: String,
        help: String,
        size: CGFloat = 44,
        symbolSize: CGFloat = 18,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: symbolSize, weight: .medium))
                .frame(width: size, height: size)
        }
        .buttonStyle(.bordered)
        .buttonBorderShape(.circle)
        .accessibilityLabel(accessibilityLabel)
        .help(help)
    }

    private var miniCommandGrid: some View {
        VStack(alignment: .center, spacing: 8) {
            remoteIconButton(
                systemImage: "chevron.up",
                accessibilityLabel: "Up",
                help: "Up",
                size: 32,
                symbolSize: 14
            ) {
                viewModel.sendCommand("up")
            }

            HStack(spacing: 8) {
                remoteIconButton(
                    systemImage: "chevron.left",
                    accessibilityLabel: "Left",
                    help: "Left",
                    size: 32,
                    symbolSize: 14
                ) {
                    viewModel.sendCommand("left")
                }

                Button {
                    viewModel.sendCommand("select")
                } label: {
                    Image(systemName: "circle.inset.filled")
                        .font(.system(size: 14, weight: .semibold))
                        .frame(width: 32, height: 32)
                }
                .buttonStyle(.borderedProminent)
                .buttonBorderShape(.circle)
                .accessibilityLabel("Select")

                remoteIconButton(
                    systemImage: "chevron.right",
                    accessibilityLabel: "Right",
                    help: "Right",
                    size: 32,
                    symbolSize: 14
                ) {
                    viewModel.sendCommand("right")
                }
            }

            remoteIconButton(
                systemImage: "chevron.down",
                accessibilityLabel: "Down",
                help: "Down",
                size: 32,
                symbolSize: 14
            ) {
                viewModel.sendCommand("down")
            }

            HStack(spacing: 8) {
                remoteIconButton(
                    systemImage: "chevron.backward",
                    accessibilityLabel: "Menu",
                    help: "Menu",
                    size: 32,
                    symbolSize: 14
                ) {
                    viewModel.sendCommand("menu")
                }

                Button {
                    if homeHoldTriggered {
                        homeHoldTriggered = false
                    } else {
                        viewModel.sendCommand("home")
                    }
                } label: {
                    Image(systemName: "tv")
                        .font(.system(size: 14, weight: .medium))
                        .frame(width: 32, height: 32)
                }
                .buttonStyle(.bordered)
                .buttonBorderShape(.circle)
                .accessibilityLabel("Home")
                .simultaneousGesture(
                    LongPressGesture(minimumDuration: 0.55)
                        .onEnded { _ in
                            guard viewModel.areControlsEnabled else { return }
                            homeHoldTriggered = true
                            viewModel.sendCommand("home", action: "Hold")
                        }
                )

                remoteIconButton(
                    systemImage: "playpause.fill",
                    accessibilityLabel: "Play/Pause",
                    help: "Play/Pause",
                    size: 32,
                    symbolSize: 14
                ) {
                    viewModel.sendCommand("play_pause")
                }
            }

            HStack(spacing: 8) {
                remoteIconButton(
                    systemImage: "speaker.minus.fill",
                    accessibilityLabel: "Volume Down",
                    help: "Volume Down",
                    size: 32,
                    symbolSize: 14
                ) {
                    viewModel.sendCommand("volume_down")
                }

                remoteIconButton(
                    systemImage: "speaker.plus.fill",
                    accessibilityLabel: "Volume Up",
                    help: "Volume Up",
                    size: 32,
                    symbolSize: 14
                ) {
                    viewModel.sendCommand("volume_up")
                }

                remoteIconButton(
                    systemImage: "keyboard",
                    accessibilityLabel: "Keyboard Input",
                    help: "Keyboard Input",
                    size: 32,
                    symbolSize: 14
                ) {
                    viewModel.toggleManualKeyboardMode()
                }
            }
        }
        .disabled(!viewModel.areControlsEnabled)
    }

    @ViewBuilder
    private var miniPowerPanel: some View {
        remoteIconButton(
            systemImage: "power",
            accessibilityLabel: viewModel.lastKnownPowerState == .on ? "Turn Off" : "Turn On",
            help: viewModel.lastKnownPowerState == .on ? "Turn Off" : "Turn On",
            size: 32,
            symbolSize: 14
        ) {
            viewModel.togglePowerState()
        }
        .disabled(!viewModel.areControlsEnabled)
    }

    private func updateWindowForMiniMode(_ isMini: Bool) {
        guard let window = NSApplication.shared.keyWindow else { return }
        
        if isMini {
            // Mini mode: semi-transparent, no title bar buttons, no title
            window.styleMask = [.borderless, .resizable]
            window.backgroundColor = .clear
            window.isOpaque = false
            window.title = ""
            window.titlebarAppearsTransparent = true
            window.titleVisibility = .hidden
            window.minSize = NSSize(width: 180, height: 250)
            window.maxSize = NSSize(width: 300, height: 400)
            window.setContentSize(NSSize(width: 200, height: 300))
            window.level = .floating
        } else {
            // Exit mini mode: close current window and open a new regular app window
            window.close()
            openWindow(id: "main")
        }
    }

    @ViewBuilder
    private var powerPanel: some View {
#if DEBUG
        VStack(alignment: .center, spacing: 10) {
            HStack(spacing: 12) {
                Button(action: { viewModel.togglePowerState() }) {
                    Label(
                        viewModel.lastKnownPowerState == .on ? "Turn Off" : "Turn On",
                        systemImage: "power"
                    )
                }
                .buttonStyle(.bordered)
                .buttonBorderShape(.capsule)
                .help("Toggle Power (⌃⌘O)")

                Button(action: { viewModel.requestPowerState() }) {
                    Label("Check Status", systemImage: "arrow.clockwise")
                }
                .buttonStyle(.bordered)
                .buttonBorderShape(.capsule)
            }
            .controlSize(.large)
        }
        .disabled(!viewModel.areControlsEnabled)
#else
        HStack {
            Spacer()
            Button(action: { viewModel.togglePowerState() }) {
                Label(
                    viewModel.lastKnownPowerState == .on ? "Turn Off" : "Turn On",
                    systemImage: "power"
                )
            }
            .buttonStyle(.bordered)
            .buttonBorderShape(.capsule)
            .controlSize(.large)
            .help("Toggle Power (⌃⌘O)")
            Spacer()
        }
        .disabled(!viewModel.areControlsEnabled)
#endif
    }

    private var statusBar: some View {
        VStack(spacing: 0) {
            Divider()
            HStack(spacing: 8) {
                Circle()
                    .fill(statusIndicatorColor)
                    .frame(width: 7, height: 7)

                Text(statusBarText)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .help(statusBarText)

                Spacer(minLength: 8)

                if let device = viewModel.selectedDevice, viewModel.isDeviceConnected {
                    Text(device.name)
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 5)
            .frame(maxWidth: .infinity)
            .background(.bar)
        }
    }

    private var statusIndicatorColor: Color {
        if viewModel.isDeviceConnected {
            return .green
        } else if viewModel.isSelectedDevicePaired {
            return .orange
        } else {
            return .secondary.opacity(0.5)
        }
    }

    private var statusBarText: String {
        if let status = viewModel.statusMessage, !status.isEmpty {
            return status
        }
        if viewModel.isLoading {
            return "Scanning for devices…"
        }
        if let device = viewModel.selectedDevice {
            if viewModel.isDeviceConnected {
                return "Connected to \(device.name)"
            } else if viewModel.isSelectedDevicePaired {
                return "Connecting to \(device.name)…"
            } else {
                return "\(device.name) is not paired"
            }
        }
        return "No device connected"
    }

    @ViewBuilder
    private var permissionBanner: some View {
        if viewModel.localNetworkPermission == .denied {
            HStack(spacing: 12) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.yellow)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Atmo doesn't have Local Network access")
                        .font(.headline)
                    Text("Device discovery needs the Local Network permission.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("Open Settings") {
                    viewModel.resetLocalNetworkPermission()
                }
            }
            .padding()
            .frame(maxWidth: .infinity)
            .background(Color.yellow.opacity(0.12))
            .cornerRadius(8)
        }
    }
}

@MainActor
enum WindowTitleController {
    private static let logger = OSLog(subsystem: "io.bino.atmo", category: "WindowTitle")
    private static var pendingToolbarRetryCounts: [ObjectIdentifier: Int] = [:]
    private static let maxToolbarRetryCount = 8
    private static let toolbarRetryInterval: TimeInterval = 0.12
    static func baseTitle(bundle: Bundle = .main) -> String {
        bundle.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String
            ?? bundle.object(forInfoDictionaryKey: "CFBundleName") as? String
            ?? "Atmo"
    }

    static func composedTitle(base: String, deviceName: String?) -> String {
        guard let deviceName, !deviceName.isEmpty else { return base }
        return "\(base) - \(deviceName)"
    }

    static func applyTitle(deviceName: String?, to window: WindowTitleWritable?, bundle: Bundle = .main) {
        guard let window else { return }
        // Hide the title instead of setting it
        window.titleVisibility = .hidden
        debugLog("Hidden window title", metadata: ["window": String(describing: window)])
    }

    static func applyTitleToKeyWindow(deviceName: String?, bundle: Bundle = .main, application: NSApplication = .shared) {
#if DEBUG
        if let keyWindow = application.keyWindow {
            debugLog("Updating key window", metadata: ["window": String(describing: keyWindow)])
            applyTitle(deviceName: deviceName, to: keyWindow, bundle: bundle)
        } else if let mainWindow = application.mainWindow {
            debugLog("Updating main window", metadata: ["window": String(describing: mainWindow)])
            applyTitle(deviceName: deviceName, to: mainWindow, bundle: bundle)
        } else {
            debugLog("No window to update", metadata: ["device": deviceName ?? "none"])
        }
#else
        if let keyWindow = application.keyWindow {
            applyTitle(deviceName: deviceName, to: keyWindow, bundle: bundle)
        } else if let mainWindow = application.mainWindow {
            applyTitle(deviceName: deviceName, to: mainWindow, bundle: bundle)
        }
#endif
    }

    static func debugLog(_ message: String, metadata: [String: String] = [:]) {
#if DEBUG
        let formattedMetadata = metadata.map { "\($0.key)=\($0.value)" }.joined(separator: " ")
        let fullMessage = formattedMetadata.isEmpty ? message : "\(message) \(formattedMetadata)"
        os_log("%{public}@", log: logger, type: .debug, fullMessage)
        Task { await DebugLog.shared.append(fullMessage) }
#endif
    }

    @MainActor
    private static func stripSidebarToggle(from window: NSWindow) {
        // Removed: No longer stripping system toggleSidebar
        debugLog("Sidebar toggle stripping skipped", metadata: ["window": String(describing: window)])
    }
}

@MainActor
protocol WindowTitleWritable: AnyObject {
    var title: String { get set }
    var titleVisibility: NSWindow.TitleVisibility { get set }
}

extension NSWindow: WindowTitleWritable {}

#if canImport(PreviewsMacros)
#Preview("ContentView") {
    ContentView()
        .environmentObject(BridgeViewModel.preview)
}

private actor PreviewBridgeService: BridgeServiceProtocol {
    func scan(mock: Bool) async throws -> [BridgeDevice] {
        PreviewData.devices
    }

    func pair(identifier: String, protocolName: String, pin: String?, mock: Bool) async throws -> PairResponse {
        PairResponse(status: "paired", identifier: identifier, protocolName: protocolName, credentialsSaved: true, credentials: "token")
    }

    func sendCommand(identifier: String, command: String, action: String, mock: Bool) async throws -> CommandResponse {
        CommandResponse(status: "ok", identifier: identifier, command: command, action: action, mock: mock)
    }

    func power(identifier: String, action: String, mock: Bool) async throws -> PowerResponse {
        PowerResponse(status: "ok", identifier: identifier, power: action, powerState: action == "status" ? "on" : nil)
    }

    func keyboard(identifier: String, action: KeyboardAction, text: String?, mock: Bool) async throws -> KeyboardResponse {
        KeyboardResponse(status: "ok", identifier: identifier, action: action.rawValue, text: text ?? "", state: .focused, mock: mock)
    }

    func sessionEvents() async -> AsyncStream<SessionEvent> {
        AsyncStream { _ in }
    }

    func unpair(identifier: String, protocolName: String, mock: Bool) async throws -> UnpairResponse {
        UnpairResponse(status: "unpaired", identifier: identifier, protocolName: protocolName, credentialsRemoved: true)
    }

    func clearStorage(mock: Bool) async throws -> ClearStorageResponse {
        ClearStorageResponse(status: "cleared", cleared: true, path: "preview")
    }

    func cancelPair(identifier: String, protocolName: String) async {
        // no-op for previews
    }
}

private enum PreviewData {
    static let devices: [BridgeDevice] = [
        BridgeDevice(
            id: "demo",
            name: "Living Room",
            address: "10.0.0.10",
            deepSleep: false,
            identifiers: ["demo"],
            protocols: [
                BridgeProtocol(
                    protocolName: "Companion",
                    identifier: "companion-demo",
                    port: 49153,
                    requiresPassword: true,
                    pairing: "available",
                    credentialsPresent: false,
                    passwordPresent: false,
                    enabled: true
                ),
                BridgeProtocol(
                    protocolName: "AirPlay",
                    identifier: "airplay-demo",
                    port: 7000,
                    requiresPassword: false,
                    pairing: "not_needed",
                    credentialsPresent: true,
                    passwordPresent: false,
                    enabled: true
                )
            ],
            mainIdentifier: "demo-main"
        )
    ]
}

private extension ContentView {
}

private extension BridgeViewModel {
    static var preview: BridgeViewModel {
        let viewModel = BridgeViewModel(service: PreviewBridgeService())
        viewModel.devices = PreviewData.devices
        viewModel.selectedDevice = viewModel.devices.first
        viewModel.statusMessage = "Ready"
        viewModel.launchesAtLogin = true
        return viewModel
    }
}
#endif
