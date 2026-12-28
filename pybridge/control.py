"""Control and power command execution via pyatv."""

from __future__ import annotations

import asyncio
import contextlib
import inspect
import json
import sys
import warnings
from dataclasses import dataclass
from typing import Any, Optional

from pyatv import connect, interface
from pyatv import exceptions as pyatv_exceptions
from pyatv.const import DeviceState, InputAction, KeyboardFocusState, PowerState, Protocol
PYATV_ERROR = getattr(
    pyatv_exceptions,
    "PyatvError",
    getattr(pyatv_exceptions, "PyATVError", Exception),
)
from pyatv.interface import AppleTV, BaseConfig, Storage

with contextlib.suppress(Exception):
    from pyatv.protocols.companion import CompanionPower

    _orig_companion_power_init = CompanionPower.initialize

    async def _timed_companion_power_init(self) -> None:
        try:
            await asyncio.wait_for(_orig_companion_power_init(self), timeout=3.0)
        except Exception:
            self._power_state = PowerState.Unknown

    CompanionPower.initialize = _timed_companion_power_init

from .device_lookup import select_config
from .discovery import DiscoveryOptions, scan_configs
from .storage import load_storage


class ControlError(Exception):
    """Raised when sending a command fails."""


@dataclass
class CommandOptions:
    """Incoming CLI options for remote commands."""

    identifier: str
    command: str
    action: str = "SingleTap"
    protocol: Optional[str] = None
    storage_path: Optional[str] = None
    use_storage: bool = True
    mock: bool = False


@dataclass
class PowerOptions:
    """Incoming CLI options for power commands."""

    identifier: str
    action: str
    protocol: Optional[str] = None
    storage_path: Optional[str] = None
    use_storage: bool = True
    mock: bool = False


@dataclass
class SessionOptions:
    """Options for maintaining a persistent command session."""

    identifier: str
    protocol: Optional[str] = None
    storage_path: Optional[str] = None
    use_storage: bool = True
    mock: bool = False


async def execute_command(options: CommandOptions) -> dict:
    """Execute a remote control command."""

    if options.mock:
        return {
            "status": "ok",
            "identifier": options.identifier,
            "command": options.command,
            "action": options.action,
            "mock": True,
        }

    loop = asyncio.get_running_loop()

    storage: Optional[Storage] = None
    if options.use_storage:
        storage = await load_storage(loop, options.storage_path)

    configs = await scan_configs(
        DiscoveryOptions(
            timeout=5,
            protocol=options.protocol,
            identifier=None,
            storage_path=options.storage_path,
            use_storage=options.use_storage,
        ),
        storage=storage,
    )

    config = select_config(configs, options.identifier)
    if config is None:
        raise ControlError("device not found")

    action = _parse_action(options.action)

    command = options.command.lower()

    atv = await _connect_device(config, loop, storage, protocol=options.protocol)

    try:
        await _invoke_remote(atv, command, action)
    finally:
        atv.close()

    return {
        "status": "ok",
        "identifier": config.identifier,
        "command": command,
        "action": action.name,
    }


async def execute_power(options: PowerOptions) -> dict:
    """Execute a power command."""

    if options.mock:
        action = options.action.lower()
        if action == "status":
            return {
                "status": "ok",
                "identifier": options.identifier,
                "power_state": "on",
                "mock": True,
            }
        return {
            "status": "ok",
            "identifier": options.identifier,
            "power": options.action,
            "mock": True,
        }

    loop = asyncio.get_running_loop()

    storage: Optional[Storage] = None
    if options.use_storage:
        storage = await load_storage(loop, options.storage_path)

    configs = await scan_configs(
        DiscoveryOptions(
            timeout=5,
            protocol=options.protocol,
            identifier=None,
            storage_path=options.storage_path,
            use_storage=options.use_storage,
        ),
        storage=storage,
    )

    config = select_config(configs, options.identifier)
    if config is None:
        raise ControlError("device not found")

    atv = await _connect_device(config, loop, storage, protocol=options.protocol)

    try:
        power = atv.power
        action = options.action.lower()
        if action == "on":
            await power.turn_on()
        elif action == "off":
            await power.turn_off()
        elif action == "status":
            state = await _resolve_power_state(atv, power)
            return {
                "status": "ok",
                "identifier": config.identifier,
                "power_state": state.name if isinstance(state, PowerState) else str(state),
            }
        else:
            raise ControlError(f"unknown power action: {options.action}")
    finally:
        atv.close()

    return {
        "status": "ok",
        "identifier": config.identifier,
        "power": options.action,
    }


async def _connect_device(
    config: BaseConfig,
    loop: asyncio.AbstractEventLoop,
    storage: Optional[Storage],
    protocol: Optional[str] = None,
) -> AppleTV:
    try:
        atv = await connect(config, loop, storage=storage)
    except PYATV_ERROR as exc:
        raise ControlError(str(exc)) from exc

    _apply_protocol_takeover(atv, requested_protocol=protocol)
    return atv


def _apply_protocol_takeover(
    atv: AppleTV, requested_protocol: Optional[str] = None
) -> None:
    """Ensure remote control and power interfaces use the appropriate protocol.

    If a specific protocol is requested, take over that protocol.
    Otherwise, if Companion protocol is available (paired/connected), take over
    Companion for RemoteControl and Power so that modern tvOS devices (tvOS 15+)
    receive HID button presses via Companion rather than unauthenticated/deprecated MRP.
    """
    takeover_fn = getattr(atv, "takeover", None)
    if not callable(takeover_fn):
        return

    protocol_handlers = getattr(atv, "_protocol_handlers", {})

    target_proto: Optional[Protocol] = None
    if requested_protocol:
        try:
            parsed = Protocol[requested_protocol]
            if parsed in protocol_handlers:
                target_proto = parsed
        except KeyError:
            pass

    if target_proto is None and Protocol.Companion in protocol_handlers:
        target_proto = Protocol.Companion

    if target_proto is not None:
        with contextlib.suppress(Exception):
            takeover_fn(
                target_proto,
                interface.RemoteControl,
                interface.Power,
                interface.Keyboard,
            )


def _parse_action(name: str) -> InputAction:
    try:
        return InputAction[name]
    except KeyError as exc:
        raise ControlError(f"unknown input action: {name}") from exc


async def _invoke_remote(
    atv: AppleTV,
    command: str,
    action: InputAction,
) -> None:
    remote = atv.remote_control

    directional_commands = {
        "home": remote.home,
        "menu": remote.menu,
        "select": remote.select,
        "up": remote.up,
        "down": remote.down,
        "left": remote.left,
        "right": remote.right,
    }

    if command in directional_commands:
        await directional_commands[command](action=action)
        return

    if command in {"play_pause", "playpause"}:
        await _invoke_play_pause(atv)
        return

    if command in {"volume_up", "volumeup"}:
        await _invoke_volume(atv, up=True)
        return

    if command in {"volume_down", "volumedown"}:
        await _invoke_volume(atv, up=False)
        return

    raise ControlError(f"unsupported command: {command}")


async def _invoke_volume(atv: AppleTV, up: bool) -> None:
    """Send a volume step.

    Prefer the RemoteControl HID button: it mirrors the Siri Remote (including
    HDMI-CEC control of the attached TV/receiver) and returns immediately.
    Fall back to the Audio interface, which waits for volume feedback from the
    device and can time out when no volume-capable output is active.
    """
    remote = atv.remote_control
    press = remote.volume_up if up else remote.volume_down

    try:
        # RemoteControl.volume_up/down are deprecated in favour of Audio, but
        # used deliberately here; keep the DeprecationWarning off stderr, which
        # the app treats as a fatal session error. pyatv's decorator forces the
        # warning filter on, so capture (record=True) rather than filter.
        with warnings.catch_warnings(record=True):
            await press()
        return
    except (pyatv_exceptions.CommandError, pyatv_exceptions.NotSupportedError):
        pass
    except PYATV_ERROR as exc:
        raise ControlError(str(exc)) from exc

    audio = getattr(atv, "audio", None)
    if audio is None:
        raise ControlError("volume control not supported")

    fallback = audio.volume_up if up else audio.volume_down
    try:
        await fallback()
    except asyncio.TimeoutError as exc:
        raise ControlError("volume command timed out") from exc
    except (pyatv_exceptions.CommandError, pyatv_exceptions.NotSupportedError) as exc:
        raise ControlError(str(exc) or "volume control not supported") from exc
    except PYATV_ERROR as exc:
        raise ControlError(str(exc)) from exc


async def _invoke_play_pause(atv: AppleTV) -> None:
    remote = atv.remote_control

    try:
        await remote.play_pause()
    except (pyatv_exceptions.CommandError, pyatv_exceptions.NotSupportedError) as exc:
        await _fallback_play_pause(atv, exc)
    except PYATV_ERROR as exc:
        raise ControlError(str(exc)) from exc


async def _fallback_play_pause(atv: AppleTV, original_exc: Exception) -> None:
    failure_message = str(original_exc) or "play/pause command failed"

    metadata = getattr(atv, "metadata", None)
    if metadata is None:
        raise ControlError(failure_message) from original_exc

    try:
        playing = await metadata.playing()
    except PYATV_ERROR as exc:  # pragma: no cover - defensive
        raise ControlError(failure_message) from exc

    state = getattr(playing, "device_state", None) or DeviceState.Idle
    remote = atv.remote_control

    try:
        if state == DeviceState.Playing:
            await remote.pause()
        else:
            await remote.play()
    except (pyatv_exceptions.CommandError, pyatv_exceptions.NotSupportedError) as exc:
        raise ControlError(str(exc)) from exc
    except PYATV_ERROR as exc:  # pragma: no cover - defensive
        raise ControlError(str(exc)) from exc


class _SessionKeyboardListener(interface.KeyboardListener):
    """Forwards tvOS virtual keyboard focus updates to the session stdout stream."""

    def focusstate_update(
        self,
        old_state: KeyboardFocusState,
        new_state: KeyboardFocusState,
    ) -> None:
        _emit_session_payload(
            {
                "type": "event",
                "event": "keyboard_focus",
                "state": _normalize_keyboard_focus_state(new_state),
            }
        )


def _normalize_keyboard_focus_state(state: Any) -> str:
    if isinstance(state, KeyboardFocusState):
        return state.name.lower()
    raw = str(getattr(state, "name", state)).strip().lower()
    if raw.endswith(".focused") or raw == "focused":
        return "focused"
    if raw.endswith(".unfocused") or raw == "unfocused":
        return "unfocused"
    return "unknown"


def _safe_keyboard_focus_state(atv: Any) -> str:
    keyboard = getattr(atv, "keyboard", None)
    if keyboard is None:
        return "unknown"
    try:
        return _normalize_keyboard_focus_state(keyboard.text_focus_state)
    except Exception:
        return "unknown"


async def run_command_session(options: SessionOptions) -> int:
    """Maintain a persistent connection for command and power handling."""

    if options.mock:
        await _run_mock_session(options)
        return 0

    loop = asyncio.get_running_loop()

    storage: Optional[Storage] = None
    if options.use_storage:
        storage = await load_storage(loop, options.storage_path)

    configs = await scan_configs(
        DiscoveryOptions(
            timeout=5,
            protocol=options.protocol,
            identifier=None,
            storage_path=options.storage_path,
            use_storage=options.use_storage,
        ),
        storage=storage,
    )

    config = select_config(configs, options.identifier)
    if config is None:
        _emit_session_payload({"status": "error", "error": "device not found", "fatal": True})
        return 2

    try:
        atv = await _connect_device(config, loop, storage, protocol=options.protocol)
    except ControlError as exc:
        _emit_session_payload({"status": "error", "error": str(exc), "fatal": True})
        return 2

    keyboard = getattr(atv, "keyboard", None)
    if keyboard is not None:
        with contextlib.suppress(Exception):
            keyboard.listener = _SessionKeyboardListener()

    _emit_session_payload(
        {
            "status": "ready",
            "identifier": config.identifier,
            "name": getattr(config, "name", None),
            "keyboard_focus_state": _safe_keyboard_focus_state(atv),
        }
    )

    try:
        graceful = await _session_loop(atv)
    finally:
        if keyboard is not None:
            with contextlib.suppress(Exception):
                keyboard.listener = None
        atv.close()

    return 0 if graceful else 1


async def _session_loop(atv: AppleTV) -> bool:
    loop = asyncio.get_running_loop()
    session_lock = asyncio.Lock()
    fatal = False
    while True:
        line = await loop.run_in_executor(None, sys.stdin.readline)
        if not line:
            break

        message = line.strip()
        if not message:
            continue

        try:
            payload = json.loads(message)
        except json.JSONDecodeError:
            _emit_session_payload({"status": "error", "error": "invalid json"})
            continue

        msg_type = payload.get("type")
        should_continue = True
        async with session_lock:
            if msg_type == "command":
                should_continue = await _session_handle_command(atv, payload)
            elif msg_type == "power":
                should_continue = await _session_handle_power(atv, payload)
            elif msg_type == "keyboard":
                should_continue = await _session_handle_keyboard(atv, payload)
            elif msg_type == "close":
                _emit_session_payload({"status": "closing"})
                break
            else:
                _emit_session_payload({"status": "error", "error": "unknown message type"})

        if not should_continue:
            fatal = True
            break

    return not fatal


async def _session_handle_command(atv: AppleTV, payload: dict) -> bool:
    command = payload.get("command")
    action_name = payload.get("action", "SingleTap")

    if not command:
        _emit_session_payload({"status": "error", "type": "command", "error": "missing command"})
        return True

    try:
        action = _parse_action(action_name)
        await _invoke_remote(atv, command.lower(), action)
    except ControlError as exc:
        _emit_session_payload(
            {
                "status": "error",
                "type": "command",
                "command": command,
                "error": str(exc),
            }
        )
        return True
    except PYATV_ERROR as exc:  # pragma: no cover - defensive
        _emit_session_payload(
            {
                "status": "error",
                "type": "command",
                "command": command,
                "error": str(exc),
                "fatal": True,
            }
        )
        return False

    _emit_session_payload(
        {
            "status": "ok",
            "type": "command",
            "command": command.lower(),
            "action": action.name,
        }
    )
    return True


async def _session_handle_power(atv: AppleTV, payload: dict) -> bool:
    action = payload.get("action")
    if not action:
        _emit_session_payload({"status": "error", "type": "power", "error": "missing action"})
        return True

    lower_action = str(action).lower()
    try:
        power = atv.power
        if lower_action == "on":
            await power.turn_on()
            result = {"power": "on"}
        elif lower_action == "off":
            await power.turn_off()
            result = {"power": "off"}
        elif lower_action == "status":
            state = await _resolve_power_state(atv, power)
            value = state.name if isinstance(state, PowerState) else str(state)
            result = {"power_state": value}
        else:
            raise ControlError(f"unknown power action: {action}")
    except ControlError as exc:
        _emit_session_payload(
            {
                "status": "error",
                "type": "power",
                "action": action,
                "error": str(exc),
            }
        )
        return True
    except PYATV_ERROR as exc:  # pragma: no cover - defensive
        _emit_session_payload(
            {
                "status": "error",
                "type": "power",
                "action": action,
                "error": str(exc),
                "fatal": True,
            }
        )
        return False

    response = {"status": "ok", "type": "power"}
    response.update(result)
    _emit_session_payload(response)
    return True


async def _session_handle_keyboard(atv: AppleTV, payload: dict) -> bool:
    action = payload.get("action")
    if not action:
        _emit_session_payload({"status": "error", "type": "keyboard", "error": "missing action"})
        return True

    lower_action = str(action).lower()
    keyboard = getattr(atv, "keyboard", None)
    if keyboard is None:
        _emit_session_payload(
            {
                "status": "error",
                "type": "keyboard",
                "action": lower_action,
                "error": "keyboard interface not supported",
            }
        )
        return True

    try:
        if lower_action == "get":
            text = await keyboard.text_get()
            result: dict[str, Any] = {"text": "" if text is None else str(text)}
        elif lower_action == "set":
            text = str(payload.get("text", ""))
            await keyboard.text_set(text)
            result = {"text": text}
        elif lower_action == "append":
            text = str(payload.get("text", ""))
            await keyboard.text_append(text)
            result = {"text": text}
        elif lower_action == "clear":
            await keyboard.text_clear()
            result = {"text": ""}
        elif lower_action == "focus_state":
            result = {"state": _safe_keyboard_focus_state(atv)}
        else:
            raise ControlError(f"unknown keyboard action: {action}")
    except (ControlError, pyatv_exceptions.NotSupportedError) as exc:
        _emit_session_payload(
            {
                "status": "error",
                "type": "keyboard",
                "action": lower_action,
                "error": str(exc),
            }
        )
        return True
    except PYATV_ERROR as exc:  # pragma: no cover - defensive
        _emit_session_payload(
            {
                "status": "error",
                "type": "keyboard",
                "action": lower_action,
                "error": str(exc),
                "fatal": True,
            }
        )
        return False

    response: dict[str, Any] = {"status": "ok", "type": "keyboard", "action": lower_action}
    response.update(result)
    _emit_session_payload(response)
    return True


async def _resolve_power_state(atv: Any, power: Any = None) -> Any:
    """Return current power state accurately without assuming asleep devices are on."""

    if power is None:
        power = getattr(atv, "power", None)

    # 1. Prefer the live protocol power_state (e.g. Companion SystemStatus / MRP)
    if power is not None:
        with contextlib.suppress(BaseException):
            attribute = getattr(power, "power_state", None)
            if callable(attribute):
                try:
                    result = attribute()
                except TypeError:
                    result = attribute
                else:
                    if inspect.isawaitable(result):
                        result = await result
            elif inspect.isawaitable(attribute):
                result = await attribute
            else:
                result = attribute

            if result is not None:
                state_str = str(getattr(result, "name", result)).lower()
                if "unknown" not in state_str and not state_str.endswith(".unknown"):
                    return result

        with contextlib.suppress(BaseException):
            raw_state = getattr(power, "_power_state", None)
            if raw_state is not None:
                state_str = str(getattr(raw_state, "name", raw_state)).lower()
                if "unknown" not in state_str and not state_str.endswith(".unknown"):
                    return raw_state

    # 2. Fall back to device config deep_sleep ONLY when explicitly True.
    # Modern Apple TVs advertise deep_sleep=False even while asleep (LED off)
    # because they stay reachable for Companion/HomeKit/AirPlay.
    config = getattr(atv, "_config", None)
    if config is not None:
        with contextlib.suppress(BaseException):
            if getattr(config, "deep_sleep", None) is True:
                return PowerState.Off

    return PowerState.Unknown


async def _run_mock_session(options: SessionOptions) -> None:
    loop = asyncio.get_running_loop()
    power_state = "on"
    mock_text = ""
    mock_focus_state = "unfocused"

    _emit_session_payload(
        {
            "status": "ready",
            "identifier": options.identifier,
            "keyboard_focus_state": mock_focus_state,
            "mock": True,
        }
    )

    while True:
        line = await loop.run_in_executor(None, sys.stdin.readline)
        if not line:
            break

        message = line.strip()
        if not message:
            continue

        try:
            payload = json.loads(message)
        except json.JSONDecodeError:
            _emit_session_payload({"status": "error", "error": "invalid json"})
            continue

        msg_type = payload.get("type")
        if msg_type == "command":
            command = payload.get("command", "")
            action = str(payload.get("action", "SingleTap"))
            _emit_session_payload(
                {
                    "status": "ok",
                    "type": "command",
                    "command": command.lower(),
                    "action": action,
                    "mock": True,
                }
            )
        elif msg_type == "power":
            action = str(payload.get("action", "status")).lower()
            if action == "on":
                power_state = "on"
                response = {"power": "on"}
            elif action == "off":
                power_state = "off"
                response = {"power": "off"}
            else:
                response = {"power_state": power_state}
            result = {"status": "ok", "type": "power"}
            result.update(response)
            _emit_session_payload(result)
        elif msg_type == "keyboard":
            action = str(payload.get("action", "")).lower()
            if action == "get":
                _emit_session_payload(
                    {
                        "status": "ok",
                        "type": "keyboard",
                        "action": "get",
                        "text": mock_text,
                        "mock": True,
                    }
                )
            elif action == "set":
                mock_text = str(payload.get("text", ""))
                _emit_session_payload(
                    {
                        "status": "ok",
                        "type": "keyboard",
                        "action": "set",
                        "text": mock_text,
                        "mock": True,
                    }
                )
            elif action == "append":
                mock_text += str(payload.get("text", ""))
                _emit_session_payload(
                    {
                        "status": "ok",
                        "type": "keyboard",
                        "action": "append",
                        "text": mock_text,
                        "mock": True,
                    }
                )
            elif action == "clear":
                mock_text = ""
                _emit_session_payload(
                    {
                        "status": "ok",
                        "type": "keyboard",
                        "action": "clear",
                        "text": "",
                        "mock": True,
                    }
                )
            elif action == "focus_state":
                _emit_session_payload(
                    {
                        "status": "ok",
                        "type": "keyboard",
                        "action": "focus_state",
                        "state": mock_focus_state,
                        "mock": True,
                    }
                )
            elif action == "simulate_focus":
                mock_focus_state = _normalize_keyboard_focus_state(payload.get("state", "unfocused"))
                _emit_session_payload(
                    {
                        "type": "event",
                        "event": "keyboard_focus",
                        "state": mock_focus_state,
                        "mock": True,
                    }
                )
                _emit_session_payload(
                    {
                        "status": "ok",
                        "type": "keyboard",
                        "action": "simulate_focus",
                        "state": mock_focus_state,
                        "mock": True,
                    }
                )
            else:
                _emit_session_payload(
                    {
                        "status": "error",
                        "type": "keyboard",
                        "action": action,
                        "error": f"unknown keyboard action: {action}",
                        "mock": True,
                    }
                )
        elif msg_type == "close":
            _emit_session_payload({"status": "closing", "mock": True})
            break
        else:
            _emit_session_payload({"status": "error", "error": "unknown message type"})


def _emit_session_payload(payload: dict) -> None:
    print(json.dumps(payload, separators=(",", ":")), flush=True)
