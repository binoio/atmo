import SwiftUI
import AppKit
import OSLog

struct ContentView: View {
    @EnvironmentObject private var viewModel: BridgeViewModel
    @Environment(\.openWindow) private var openWindow
    @State private var pinInput: String = ""
    @FocusState private var isKeyboardFieldFocused: Bool
    // Prevent sending a SingleTap after we've already dispatched a Hold.
    @State private var homeHoldTriggered = false
    @State private var selectHoldTriggered = false
    // Disclosure group states
    @State private var pairedDevicesExpanded = true
    @State private var discoveredDevicesExpanded = true

    var body: some View {
        Group {
            if viewModel.isMiniMode {
                miniContent
            } else {
                HStack(spacing: 0) {
                    sidebarContent
                        .frame(width: 240)
                        .frame(width: viewModel.sidebarVisible ? 240 : 0, alignment: .trailing)
                        .clipped()
                        .allowsHitTesting(viewModel.sidebarVisible)
                        .accessibilityHidden(!viewModel.sidebarVisible)

                    if viewModel.sidebarVisible {
                        Divider()
                    }

                    detailContent
                }
                .animation(.easeInOut(duration: 0.22), value: viewModel.sidebarVisible)
                .frame(minWidth: viewModel.sidebarVisible ? 580 : 340, minHeight: 480)
                .safeAreaInset(edge: .bottom, spacing: 0) {
                    if viewModel.statusBarVisible {
                        statusBar
                    }
                }
                .toolbar {
                    ToolbarItem(placement: .navigation) {
                        Button {
                            viewModel.sidebarVisible.toggle()
                        } label: {
                            Image(systemName: "sidebar.leading")
                        }
                        .help(viewModel.sidebarVisible ? "Hide Sidebar" : "Show Sidebar")
                        .accessibilityLabel(viewModel.sidebarVisible ? "Hide Sidebar" : "Show Sidebar")
                    }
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
            }
        }
        .background(
            WindowAppearanceAccessor(
                isFloating: viewModel.alwaysOnTop,
                isMiniMode: viewModel.isMiniMode,
                sidebarVisible: viewModel.sidebarVisible
            )
        )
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
        }
        .onChange(of: viewModel.isKeyboardModeActive) { _, active in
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
        case "selecthold", "select_hold", "contextmenu", "context_menu":
            viewModel.sendCommand("select", action: "Hold")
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
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                if !viewModel.pairedDevices.isEmpty {
                    DisclosureGroup(
                        isExpanded: $pairedDevicesExpanded,
                        content: {
                            VStack(alignment: .leading, spacing: 4) {
                                ForEach(viewModel.pairedDevices) { device in
                                    selectableRow(for: device)
                                }
                            }
                            .padding(.top, 4)
                        },
                        label: {
                            Text("Paired Devices")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .truncationMode(.tail)
                                .accessibilityHeading(.h2)
                        }
                    )
                }

                DisclosureGroup(
                    isExpanded: $discoveredDevicesExpanded,
                    content: {
                        VStack(alignment: .leading, spacing: 4) {
                            ForEach(viewModel.unpairedDevices) { device in
                                selectableRow(for: device)
                            }
                        }
                        .padding(.top, 4)
                    },
                    label: {
                        Text("Discovered Devices")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.tail)
                            .accessibilityHeading(.h2)
                    }
                )

                Divider()
                    .padding(.vertical, 4)

                if viewModel.isLoading {
                    HStack {
                        Spacer()
                        ProgressView()
                            .controlSize(.small)
                        Spacer()
                    }
                    .padding(.vertical, 4)
                }

                Button {
                    Task { await viewModel.refreshDevices() }
                } label: {
                    Label("Refresh Device List", systemImage: "arrow.clockwise")
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .buttonStyle(.plain)
                .padding(.horizontal, 6)
                .padding(.vertical, 4)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 12)
        }
        .background(SidebarVisualEffectBackground())
        .refreshable {
            await viewModel.refreshDevices()
        }
    }

    private var detailContent: some View {
        ScrollView {
            VStack(spacing: 24) {
                permissionBanner
                keyboardPanel
                commandGrid
                powerPanel
            }
            .frame(maxWidth: 340)
            .padding(.horizontal, 24)
            .padding(.vertical, 24)
            .frame(maxWidth: .infinity)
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
        VStack(spacing: 10) {
            if let deviceName = viewModel.selectedDevice?.name {
                Text(deviceName)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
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
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .frame(minWidth: 196, minHeight: 290)
        .background(Color(nsColor: .windowBackgroundColor))
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Button {
                    viewModel.alwaysOnTop.toggle()
                } label: {
                    Image(systemName: viewModel.alwaysOnTop ? "pin.fill" : "pin")
                }
                .help(viewModel.alwaysOnTop ? "Disable Always on Top" : "Always on Top")
                .accessibilityLabel(viewModel.alwaysOnTop ? "Disable Always on Top" : "Always on Top")

                Button {
                    viewModel.isMiniMode = false
                } label: {
                    Image(systemName: "arrow.up.left.and.arrow.down.right")
                }
                .help("Exit Compact Mode")
                .accessibilityLabel("Exit Compact Mode")
            }
        }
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
                            .lineLimit(1)
                            .truncationMode(.tail)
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
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }
                }
                Spacer(minLength: 0)

                if isSelected, supportsCompanion {
                    Button(action: {
                        viewModel.pairDevice(protocolName: "Companion")
                    }) {
                        Text(isPaired ? "Re-pair" : "Pair Device")
                            .lineLimit(1)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .fixedSize()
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
        VStack(alignment: .center, spacing: 24) {
            // Directional pad: rounded-square arrows around a prominent circular Select button
            VStack(spacing: 12) {
                remoteControlButton(
                    systemImage: "chevron.up",
                    accessibilityLabel: "Up",
                    help: "Up (⌃⌘↑)",
                    width: 60,
                    height: 52,
                    symbolSize: 22,
                    shape: .roundedSquare(16)
                ) {
                    viewModel.sendCommand("up")
                }

                HStack(spacing: 12) {
                    remoteControlButton(
                        systemImage: "chevron.left",
                        accessibilityLabel: "Left",
                        help: "Left (⌃⌘←)",
                        width: 52,
                        height: 60,
                        symbolSize: 22,
                        shape: .roundedSquare(16)
                    ) {
                        viewModel.sendCommand("left")
                    }

                    Button {
                        if selectHoldTriggered {
                            selectHoldTriggered = false
                        } else {
                            viewModel.sendCommand("select")
                        }
                    } label: {
                        Image(systemName: "circle.inset.filled")
                            .font(.system(size: 24, weight: .semibold))
                    }
                    .buttonStyle(NativeRemoteButtonStyle(width: 66, height: 66, shape: .circle, prominent: true))
                    .accessibilityLabel("Select")
                    .help("Select (⌃⌘↩) — Hold for Context Menu (⌃⌥⌘↩)")
                    .simultaneousGesture(
                        LongPressGesture(minimumDuration: 0.55)
                            .onEnded { _ in
                                guard viewModel.areControlsEnabled else { return }
                                selectHoldTriggered = true
                                viewModel.sendCommand("select", action: "Hold")
                            }
                    )

                    remoteControlButton(
                        systemImage: "chevron.right",
                        accessibilityLabel: "Right",
                        help: "Right (⌃⌘→)",
                        width: 52,
                        height: 60,
                        symbolSize: 22,
                        shape: .roundedSquare(16)
                    ) {
                        viewModel.sendCommand("right")
                    }
                }

                remoteControlButton(
                    systemImage: "chevron.down",
                    accessibilityLabel: "Down",
                    help: "Down (⌃⌘↓)",
                    width: 60,
                    height: 52,
                    symbolSize: 22,
                    shape: .roundedSquare(16)
                ) {
                    viewModel.sendCommand("down")
                }
            }

            // Navigation & media controls: circular buttons
            HStack(spacing: 18) {
                remoteControlButton(
                    systemImage: "chevron.backward",
                    accessibilityLabel: "Back / Menu",
                    help: "Back / Menu (⌃⌘M)",
                    width: 56,
                    height: 56,
                    symbolSize: 20,
                    shape: .circle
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
                        .font(.system(size: 20, weight: .medium))
                }
                .buttonStyle(NativeRemoteButtonStyle(width: 56, height: 56, shape: .circle, prominent: false))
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

                remoteControlButton(
                    systemImage: "playpause.fill",
                    accessibilityLabel: "Play/Pause",
                    help: "Play/Pause (⌃⌘P)",
                    width: 56,
                    height: 56,
                    symbolSize: 20,
                    shape: .circle
                ) {
                    viewModel.sendCommand("play_pause")
                }
            }

            // Volume pills & Keyboard rounded-square button
            HStack(spacing: 14) {
                remoteControlButton(
                    systemImage: "speaker.minus.fill",
                    accessibilityLabel: "Volume Down",
                    help: "Volume Down (⌃⌘-)",
                    width: 74,
                    height: 48,
                    symbolSize: 19,
                    shape: .capsule
                ) {
                    viewModel.sendCommand("volume_down")
                }

                remoteControlButton(
                    systemImage: "speaker.plus.fill",
                    accessibilityLabel: "Volume Up",
                    help: "Volume Up (⌃⌘=)",
                    width: 74,
                    height: 48,
                    symbolSize: 19,
                    shape: .capsule
                ) {
                    viewModel.sendCommand("volume_up")
                }

                remoteControlButton(
                    systemImage: "keyboard",
                    accessibilityLabel: viewModel.isKeyboardModeActive ? "Hide Keyboard Input" : "Keyboard Input",
                    help: viewModel.isKeyboardButtonEnabled
                        ? (viewModel.isKeyboardModeActive ? "Hide Keyboard Input (⌃⌘K)" : "Keyboard Input (⌃⌘K)")
                        : "Keyboard Input (unavailable — no Apple TV text field active)",
                    width: 54,
                    height: 48,
                    symbolSize: 19,
                    shape: .roundedSquare(14),
                    prominent: viewModel.isKeyboardModeActive
                ) {
                    viewModel.toggleManualKeyboardMode()
                }
                .disabled(!viewModel.isKeyboardButtonEnabled)
            }
        }
        .disabled(!viewModel.areControlsEnabled)
    }

    private func remoteControlButton(
        systemImage: String,
        accessibilityLabel: String,
        help: String,
        width: CGFloat,
        height: CGFloat,
        symbolSize: CGFloat,
        shape: RemoteButtonShape,
        prominent: Bool = false,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: symbolSize, weight: prominent ? .semibold : .medium))
        }
        .buttonStyle(NativeRemoteButtonStyle(width: width, height: height, shape: shape, prominent: prominent))
        .accessibilityLabel(accessibilityLabel)
        .help(help)
    }

    private var miniCommandGrid: some View {
        VStack(alignment: .center, spacing: 8) {
            remoteControlButton(
                systemImage: "chevron.up",
                accessibilityLabel: "Up",
                help: "Up",
                width: 36,
                height: 30,
                symbolSize: 14,
                shape: .roundedSquare(9)
            ) {
                viewModel.sendCommand("up")
            }

            HStack(spacing: 8) {
                remoteControlButton(
                    systemImage: "chevron.left",
                    accessibilityLabel: "Left",
                    help: "Left",
                    width: 30,
                    height: 36,
                    symbolSize: 14,
                    shape: .roundedSquare(9)
                ) {
                    viewModel.sendCommand("left")
                }

                Button {
                    if selectHoldTriggered {
                        selectHoldTriggered = false
                    } else {
                        viewModel.sendCommand("select")
                    }
                } label: {
                    Image(systemName: "circle.inset.filled")
                        .font(.system(size: 15, weight: .semibold))
                }
                .buttonStyle(NativeRemoteButtonStyle(width: 38, height: 38, shape: .circle, prominent: true))
                .accessibilityLabel("Select")
                .simultaneousGesture(
                    LongPressGesture(minimumDuration: 0.55)
                        .onEnded { _ in
                            guard viewModel.areControlsEnabled else { return }
                            selectHoldTriggered = true
                            viewModel.sendCommand("select", action: "Hold")
                        }
                )

                remoteControlButton(
                    systemImage: "chevron.right",
                    accessibilityLabel: "Right",
                    help: "Right",
                    width: 30,
                    height: 36,
                    symbolSize: 14,
                    shape: .roundedSquare(9)
                ) {
                    viewModel.sendCommand("right")
                }
            }

            remoteControlButton(
                systemImage: "chevron.down",
                accessibilityLabel: "Down",
                help: "Down",
                width: 36,
                height: 30,
                symbolSize: 14,
                shape: .roundedSquare(9)
            ) {
                viewModel.sendCommand("down")
            }

            HStack(spacing: 8) {
                remoteControlButton(
                    systemImage: "chevron.backward",
                    accessibilityLabel: "Menu",
                    help: "Menu",
                    width: 34,
                    height: 34,
                    symbolSize: 14,
                    shape: .circle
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
                }
                .buttonStyle(NativeRemoteButtonStyle(width: 34, height: 34, shape: .circle, prominent: false))
                .accessibilityLabel("Home")
                .simultaneousGesture(
                    LongPressGesture(minimumDuration: 0.55)
                        .onEnded { _ in
                            guard viewModel.areControlsEnabled else { return }
                            homeHoldTriggered = true
                            viewModel.sendCommand("home", action: "Hold")
                        }
                )

                remoteControlButton(
                    systemImage: "playpause.fill",
                    accessibilityLabel: "Play/Pause",
                    help: "Play/Pause",
                    width: 34,
                    height: 34,
                    symbolSize: 14,
                    shape: .circle
                ) {
                    viewModel.sendCommand("play_pause")
                }
            }

            HStack(spacing: 8) {
                remoteControlButton(
                    systemImage: "speaker.minus.fill",
                    accessibilityLabel: "Volume Down",
                    help: "Volume Down",
                    width: 42,
                    height: 32,
                    symbolSize: 13,
                    shape: .capsule
                ) {
                    viewModel.sendCommand("volume_down")
                }

                remoteControlButton(
                    systemImage: "speaker.plus.fill",
                    accessibilityLabel: "Volume Up",
                    help: "Volume Up",
                    width: 42,
                    height: 32,
                    symbolSize: 13,
                    shape: .capsule
                ) {
                    viewModel.sendCommand("volume_up")
                }

                remoteControlButton(
                    systemImage: "keyboard",
                    accessibilityLabel: "Keyboard Input",
                    help: "Keyboard Input",
                    width: 34,
                    height: 32,
                    symbolSize: 13,
                    shape: .roundedSquare(9),
                    prominent: viewModel.isKeyboardModeActive
                ) {
                    viewModel.toggleManualKeyboardMode()
                }
                .disabled(!viewModel.isKeyboardButtonEnabled)
            }
        }
        .disabled(!viewModel.areControlsEnabled)
    }

    @ViewBuilder
    private var miniPowerPanel: some View {
        remoteControlButton(
            systemImage: "power",
            accessibilityLabel: viewModel.lastKnownPowerState == .on ? "Turn Off" : "Turn On",
            help: viewModel.lastKnownPowerState == .on ? "Turn Off" : "Turn On",
            width: 48,
            height: 32,
            symbolSize: 14,
            shape: .capsule
        ) {
            viewModel.togglePowerState()
        }
        .disabled(!viewModel.areControlsEnabled)
    }

    @ViewBuilder
    private var powerPanel: some View {
#if DEBUG
        HStack(spacing: 12) {
            Button(action: { viewModel.togglePowerState() }) {
                Label(
                    viewModel.lastKnownPowerState == .on ? "Turn Off" : "Turn On",
                    systemImage: "power"
                )
                .font(.system(size: 14, weight: .medium))
            }
            .buttonStyle(NativeRemoteButtonStyle(width: 136, height: 44, shape: .capsule, prominent: false))
            .help("Toggle Power (⌃⌘O)")

            Button(action: { viewModel.requestPowerState() }) {
                Label("Status", systemImage: "arrow.clockwise")
                    .font(.system(size: 14, weight: .medium))
            }
            .buttonStyle(NativeRemoteButtonStyle(width: 112, height: 44, shape: .capsule, prominent: false))
        }
        .disabled(!viewModel.areControlsEnabled)
#else
        Button(action: { viewModel.togglePowerState() }) {
            Label(
                viewModel.lastKnownPowerState == .on ? "Turn Off" : "Turn On",
                systemImage: "power"
            )
            .font(.system(size: 14, weight: .medium))
        }
        .buttonStyle(NativeRemoteButtonStyle(width: 164, height: 44, shape: .capsule, prominent: false))
        .help("Toggle Power (⌃⌘O)")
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
            switch viewModel.lastKnownPowerState {
            case .on:
                return .green
            case .off:
                return .secondary
            case nil:
                return .yellow
            }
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

private struct SidebarVisualEffectBackground: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = .sidebar
        view.blendingMode = .behindWindow
        view.state = .followsWindowActiveState
        return view
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {}
}

private struct WindowAppearanceAccessor: NSViewRepresentable {
    let isFloating: Bool
    let isMiniMode: Bool
    let sidebarVisible: Bool

    static let compactWindowSize = NSSize(width: 210, height: 320)
    static let compactMinSize = NSSize(width: 196, height: 290)

    final class Coordinator {
        var lastMiniMode: Bool?
        var savedNormalSize: NSSize?
    }

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        apply(to: view, coordinator: context.coordinator)
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        apply(to: nsView, coordinator: context.coordinator)
    }

    private func apply(to view: NSView, coordinator: Coordinator) {
        let floating = isFloating
        let mini = isMiniMode
        let sidebar = sidebarVisible

        DispatchQueue.main.async {
            guard let window = view.window else { return }

            let targetLevel: NSWindow.Level = floating ? .floating : .normal
            if window.level != targetLevel {
                window.level = targetLevel
            }

            if coordinator.lastMiniMode == mini {
                return
            }

            let previousMini = coordinator.lastMiniMode
            coordinator.lastMiniMode = mini

            if mini {
                if previousMini == false {
                    coordinator.savedNormalSize = window.frame.size
                }
                window.isMovableByWindowBackground = true
                window.minSize = Self.compactMinSize

                let targetSize = Self.compactWindowSize
                let newOriginY = window.frame.maxY - targetSize.height
                let compactFrame = NSRect(
                    origin: NSPoint(x: window.frame.origin.x, y: newOriginY),
                    size: targetSize
                )
                window.setFrame(compactFrame, display: true, animate: previousMini != nil)
            } else if previousMini == true {
                window.isMovableByWindowBackground = false
                let minWidth: CGFloat = sidebar ? 580 : 340
                window.minSize = NSSize(width: minWidth, height: 480)

                let baseSize = coordinator.savedNormalSize ?? NSSize(width: 800, height: 520)
                let targetSize = NSSize(
                    width: max(minWidth, baseSize.width),
                    height: max(480, baseSize.height)
                )
                var restoredFrame = NSRect(
                    origin: NSPoint(
                        x: window.frame.origin.x,
                        y: window.frame.maxY - targetSize.height
                    ),
                    size: targetSize
                )
                if let visibleFrame = window.screen?.visibleFrame {
                    if restoredFrame.maxX > visibleFrame.maxX {
                        restoredFrame.origin.x = max(visibleFrame.minX, visibleFrame.maxX - restoredFrame.width)
                    }
                    if restoredFrame.minY < visibleFrame.minY {
                        restoredFrame.origin.y = visibleFrame.minY
                    }
                }
                window.setFrame(restoredFrame, display: true, animate: true)
            }
        }
    }
}

private enum RemoteButtonShape {
    case circle
    case capsule
    case roundedSquare(CGFloat)
}

private struct NativeRemoteButtonStyle: ButtonStyle {
    let width: CGFloat
    let height: CGFloat
    let shape: RemoteButtonShape
    let prominent: Bool

    func makeBody(configuration: Configuration) -> some View {
        NativeRemoteButtonBody(
            configuration: configuration,
            width: width,
            height: height,
            shape: shape,
            prominent: prominent
        )
    }
}

private struct NativeRemoteButtonBody: View {
    @Environment(\.isEnabled) private var isEnabled
    @State private var isHovering = false

    let configuration: ButtonStyle.Configuration
    let width: CGFloat
    let height: CGFloat
    let shape: RemoteButtonShape
    let prominent: Bool

    var body: some View {
        configuration.label
            .foregroundStyle(foregroundColor)
            .frame(width: width, height: height)
            .background(backgroundView)
            .overlay(borderView)
            .clipShape(clipShape)
            .shadow(
                color: Color.black.opacity(isEnabled ? (prominent ? 0.16 : 0.08) : 0.02),
                radius: configuration.isPressed && isEnabled ? 1 : 2.5,
                x: 0,
                y: configuration.isPressed && isEnabled ? 0.5 : 1.5
            )
            .scaleEffect(configuration.isPressed && isEnabled ? 0.96 : 1.0)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
            .animation(.easeInOut(duration: 0.25), value: isHovering)
            .onHover { hovering in
                withAnimation(.easeInOut(duration: 0.25)) {
                    isHovering = hovering
                }
            }
            .contentShape(clipShape)
    }

    private var foregroundColor: Color {
        if !isEnabled {
            return Color.secondary.opacity(0.55)
        }
        return prominent ? Color.white : Color.primary
    }

    private var fillColor: Color {
        if prominent {
            if !isEnabled {
                return Color.accentColor.opacity(0.28)
            }
            if configuration.isPressed {
                return Color.accentColor.opacity(0.82)
            }
            if isHovering {
                return Color.accentColor.opacity(0.92)
            }
            return Color.accentColor
        } else {
            let base = Color(nsColor: .controlBackgroundColor)
            if !isEnabled {
                return base.opacity(0.55)
            }
            if configuration.isPressed {
                return Color.primary.opacity(0.12)
            }
            if isHovering {
                return Color.primary.opacity(0.06)
            }
            return base
        }
    }

    @ViewBuilder
    private var backgroundView: some View {
        switch shape {
        case .circle:
            Circle().fill(fillColor)
        case .capsule:
            Capsule().fill(fillColor)
        case .roundedSquare(let radius):
            RoundedRectangle(cornerRadius: radius, style: .continuous).fill(fillColor)
        }
    }

    @ViewBuilder
    private var borderView: some View {
        let strokeColor = prominent
            ? Color.white.opacity(isEnabled ? 0.18 : 0.08)
            : Color.primary.opacity(isEnabled ? (isHovering ? 0.22 : 0.14) : 0.08)
        switch shape {
        case .circle:
            Circle().strokeBorder(strokeColor, lineWidth: 1)
        case .capsule:
            Capsule().strokeBorder(strokeColor, lineWidth: 1)
        case .roundedSquare(let radius):
            RoundedRectangle(cornerRadius: radius, style: .continuous)
                .strokeBorder(strokeColor, lineWidth: 1)
        }
    }

    private var clipShape: AnyShape {
        switch shape {
        case .circle:
            return AnyShape(Circle())
        case .capsule:
            return AnyShape(Capsule())
        case .roundedSquare(let radius):
            return AnyShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
        }
    }
}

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
