# External Input System Design Document

## Purpose

Explore solutions for communication between an external input handler and Lua running inside Hades 2. The goal is to enable custom accessibility controls that work across keyboard, mouse, and controller while respecting user configurations.

---

## Part 1: The Problem Space

### Current State

The mod currently uses game control bindings:

```lua
OnControlPressed { "Gift", function(triggerArgs)
    if OnDebugDumpObjects then
        OnDebugDumpObjects()
    end
end }
```

**Limitations:**
- Bound to game's predefined control names ("Gift", "Codex", "Inventory", etc.)
- Limited number of available bindings
- Can't add new hotkeys beyond what game exposes
- No accessibility transforms (hold-to-repeat, sticky keys, etc.)
- Controller support limited to game's mapping

### What We Want

1. **Custom hotkeys** - Any key/button can trigger mod functions
2. **Multi-input support** - Keyboard, mouse, controller unified
3. **Accessibility features** - Hold-to-repeat, timing adjustments, macros
4. **User configurable** - People can set their own bindings
5. **Non-invasive** - Works alongside game's existing controls

---

## Part 2: Communication Methods

### Method A: File-Based (Current Audio Manager Approach)

```
[External Program] --write--> [file] --read--> [Lua polls each frame]
```

**How it works:**
- External writes command to file
- Lua checks file every frame (or every N frames)
- Lua reads, executes, clears file

**Pros:**
- Dead simple
- No dependencies
- Works everywhere

**Cons:**
- Disk I/O latency (mitigated by OS caching)
- Polling overhead
- File locking concerns

**Latency:** 1-50ms depending on polling rate and OS caching

**Best for:** Low-frequency commands, proof of concept

---

### Method B: Memory-Mapped Files

```
[External Program] --write--> [memory region] <--read-- [Lua via FFI]
```

**How it works:**
- Both programs map same file into memory
- Writes appear instantly to both sides
- No actual disk I/O (OS keeps in RAM)

**Pros:**
- Very fast (memory speed)
- File-like API, easy to understand
- Cross-platform

**Cons:**
- Needs FFI or C binding on Lua side
- Slightly more complex setup
- Need synchronization (mutex/spinlock)

**Latency:** <1ms

**Best for:** High-frequency updates, low-latency requirements

---

### Method C: UDP Sockets (Localhost)

```
[External Program] --UDP packet--> [127.0.0.1:port] --recv--> [Lua socket]
```

**How it works:**
- External sends UDP datagrams to localhost
- Lua has non-blocking socket, checks each frame
- No connection overhead

**Pros:**
- Very fast
- Simple protocol
- Industry standard for game netcode

**Cons:**
- Packets can drop (usually fine on localhost)
- Need socket library in Lua
- Port management

**Latency:** <1ms on localhost

**Best for:** Real-time input, if Lua has socket access

**Question:** Does Return of Modding expose socket APIs? Need to investigate `rom.*` namespace.

---

### Method D: Named Pipes (Windows)

```
[External Program] --write--> [\\.\pipe\hades_access] --read--> [Lua]
```

**How it works:**
- Create named pipe
- Bidirectional communication
- Stream-based (like TCP but local)

**Pros:**
- Fast
- Reliable (no dropped data)
- Good Windows support

**Cons:**
- Platform-specific
- More complex than files
- Need pipe APIs in Lua

**Latency:** <1ms

**Best for:** Reliable bidirectional communication on Windows

---

### Method E: Shared Memory + Spinlock

```
[External Program] <--shared memory region--> [Lua via FFI]
         |                                        |
         +---- spinlock for synchronization ------+
```

**How it works:**
- Allocate shared memory region
- Use atomic spinlock for access control
- Direct memory read/write

**Pros:**
- Absolute fastest possible
- Zero copy
- Microsecond latency

**Cons:**
- Complex implementation
- Needs FFI/C bindings
- Easy to corrupt if bugs

**Latency:** <0.1ms

**Best for:** When every microsecond matters (probably overkill here)

---

### Recommendation for This Project

**Start with:** File-based (Method A)
- Proven to work (audio manager uses it)
- Can prototype quickly
- Good enough for input commands (not streaming data)

**Upgrade path:** Memory-mapped files (Method B) if latency becomes issue
- Same mental model as files
- Much faster

---

## Part 3: Input Handling (External Side)

### Keyboard Input

**Python libraries:**
- `pynput` - Cross-platform, high-level
- `keyboard` - Windows-focused, hook-based
- `win32api` - Low-level Windows

**Example with pynput:**
```python
from pynput import keyboard

pressed_keys = set()

def on_press(key):
    pressed_keys.add(key)
    check_bindings()

def on_release(key):
    pressed_keys.discard(key)

listener = keyboard.Listener(on_press=on_press, on_release=on_release)
listener.start()
```

**Considerations:**
- Modifier keys (Ctrl, Alt, Shift) - track separately
- Key repeat - OS sends repeated press events when held
- Focus - only respond when game is active

---

### Mouse Input

**Python libraries:**
- `pynput` - Click and movement
- `win32api` - Low-level access

**Example:**
```python
from pynput import mouse

def on_click(x, y, button, pressed):
    if pressed and is_game_focused():
        handle_mouse_button(button)

listener = mouse.Listener(on_click=on_click)
listener.start()
```

**Considerations:**
- Game captures mouse in fullscreen - may not receive events
- Position tracking probably not useful (game handles that)
- Extra mouse buttons (Mouse4, Mouse5) useful for bindings

---

### Controller Input

**Python libraries:**
- `pygame` - Good joystick support, cross-platform
- `inputs` - Simple, event-based
- `XInput` - Windows Xbox controller native

**Example with inputs:**
```python
from inputs import get_gamepad

def controller_loop():
    while True:
        events = get_gamepad()
        for event in events:
            if event.ev_type == "Key":
                handle_controller_button(event.code, event.state)
            elif event.ev_type == "Absolute":
                handle_controller_axis(event.code, event.state)
```

**Considerations:**
- Analog sticks need deadzone handling
- Triggers are analog (0-255) not binary
- Multiple controllers - which one to use?
- Button names vary by library (A/B/X/Y vs BTN_SOUTH, etc.)

---

### Focus Detection

Only process inputs when Hades 2 is the active window:

```python
import win32gui
import win32process
import psutil

def is_hades_focused():
    hwnd = win32gui.GetForegroundWindow()

    # Method 1: Window title
    title = win32gui.GetWindowText(hwnd)
    if "Hades II" in title:
        return True

    # Method 2: Process name (more reliable)
    _, pid = win32process.GetWindowThreadProcessId(hwnd)
    try:
        process = psutil.Process(pid)
        return process.name().lower() == "hades2.exe"
    except:
        return False
```

**Why this matters:**
- Don't want hotkeys firing when user is in another app
- Prevents accidental triggers
- Security consideration

---

## Part 4: Areas of Responsibility

### External Program Responsibilities

```
+------------------------------------------+
|           EXTERNAL PROGRAM               |
+------------------------------------------+
| 1. INPUT DEVICE MANAGEMENT               |
|    - Detect connected devices            |
|    - Read raw input events               |
|    - Handle device connect/disconnect    |
|                                          |
| 2. FOCUS MANAGEMENT                      |
|    - Track which window is active        |
|    - Only process when game focused      |
|    - Handle alt-tab gracefully           |
|                                          |
| 3. INPUT TRANSLATION                     |
|    - Raw input -> logical action         |
|    - Handle modifiers (Ctrl+X)           |
|    - Handle chords (A+B on controller)   |
|    - Normalize across input types        |
|                                          |
| 4. CONFIGURATION                         |
|    - Load user bindings                  |
|    - Validate config                     |
|    - Hot-reload config changes           |
|                                          |
| 5. ACCESSIBILITY TRANSFORMS              |
|    - Hold-to-repeat                      |
|    - Sticky modifiers                    |
|    - Timing adjustments                  |
|    - Input macros/sequences              |
|                                          |
| 6. COMMUNICATION                         |
|    - Send commands to Lua                |
|    - Handle acknowledgments (optional)   |
|    - Rate limiting / debouncing          |
+------------------------------------------+
            |
            | commands (e.g., "open_reward_menu")
            v
+------------------------------------------+
|              LUA SIDE                    |
+------------------------------------------+
| 1. COMMAND POLLING                       |
|    - Check for new commands each frame   |
|    - Parse command format                |
|    - Clear processed commands            |
|                                          |
| 2. STATE VALIDATION                      |
|    - Is this action valid right now?     |
|    - Check game state (in menu? combat?) |
|    - Check cooldowns                     |
|                                          |
| 3. ACTION EXECUTION                      |
|    - Call appropriate mod function       |
|    - Handle errors gracefully            |
|                                          |
| 4. FEEDBACK                              |
|    - Announce via TOLK                   |
|    - Play audio cues                     |
|    - Update state for external program   |
|                                          |
| 5. ACTION REGISTRY                       |
|    - Define available actions            |
|    - Document what each action does      |
|    - Version compatibility               |
+------------------------------------------+
```

### Why This Split?

**External handles input because:**
- Has direct access to input devices
- Can run continuously (not bound to game loop)
- Can handle accessibility transforms before sending
- Single source of truth for bindings

**Lua handles execution because:**
- Has access to game state
- Knows when actions are valid
- Can interact with game APIs
- Provides feedback through existing systems (TOLK)

### The Boundary

The boundary between them is **action commands** - simple strings or structured data:

```
External sends: "open_reward_menu"
Lua receives: checks if menu can open, opens it, announces via TOLK

External sends: "teleport_nearest_enemy"
Lua receives: checks if in combat, finds enemy, teleports, announces
```

The external program doesn't know or care about game state. It just translates inputs to action names. Lua decides if/how to execute.

---

## Part 5: Binding System Design

### Configuration Format

**Option A: JSON**
```json
{
  "bindings": {
    "open_reward_menu": {
      "keyboard": ["F5"],
      "controller": ["back+dpad_up"]
    },
    "toggle_raycast": {
      "keyboard": ["ctrl+r", "F6"],
      "mouse": ["mouse4"]
    }
  },
  "settings": {
    "hold_to_repeat_delay_ms": 500,
    "hold_to_repeat_rate_ms": 100
  }
}
```

**Option B: YAML** (more readable)
```yaml
bindings:
  open_reward_menu:
    keyboard: F5
    controller: back+dpad_up

  toggle_raycast:
    keyboard:
      - ctrl+r
      - F6
    mouse: mouse4

  announce_health:
    keyboard: h
    controller: back+a

settings:
  hold_to_repeat_delay_ms: 500
  hold_to_repeat_rate_ms: 100
```

**Option C: INI** (simplest)
```ini
[keyboard]
F5 = open_reward_menu
ctrl+r = toggle_raycast
F6 = toggle_raycast
h = announce_health

[controller]
back+dpad_up = open_reward_menu
back+a = announce_health

[mouse]
mouse4 = toggle_raycast
```

**Recommendation:** YAML for readability, JSON as fallback (no dependencies)

---

### Binding Syntax

**Keyboard:**
- Single key: `f5`, `space`, `escape`
- With modifiers: `ctrl+r`, `alt+shift+f1`
- Modifier order normalized: `ctrl+alt+x` == `alt+ctrl+x`

**Mouse:**
- Buttons: `mouse1` (left), `mouse2` (right), `mouse3` (middle), `mouse4`, `mouse5`
- With modifiers: `ctrl+mouse4`

**Controller:**
- Buttons: `a`, `b`, `x`, `y`, `lb`, `rb`, `lt`, `rt`, `back`, `start`, `lstick`, `rstick`
- D-pad: `dpad_up`, `dpad_down`, `dpad_left`, `dpad_right`
- Combinations: `back+a`, `lb+rb`
- Analog as digital: `lstick_up`, `rstick_left` (with deadzone threshold)

---

### Binding Resolution

When input comes in, how do we find matching action?

```python
class BindingResolver:
    def __init__(self, config):
        self.bindings = self._parse_bindings(config)

    def resolve(self, input_event):
        """
        input_event = {
            'type': 'keyboard' | 'mouse' | 'controller',
            'keys': set of currently pressed keys/buttons,
            'trigger': the key that was just pressed
        }
        """
        # Build the full input string
        modifiers = self._get_modifiers(input_event['keys'])
        trigger = input_event['trigger']

        # Try with modifiers first (more specific)
        if modifiers:
            full_input = '+'.join(sorted(modifiers)) + '+' + trigger
            action = self._lookup(input_event['type'], full_input)
            if action:
                return action

        # Try trigger alone
        return self._lookup(input_event['type'], trigger)
```

---

### Conflict Detection

What if user binds same key to multiple actions?

**Options:**
1. **Last wins** - Later binding overwrites earlier
2. **Error on load** - Refuse to load conflicting config
3. **Context-based** - Different actions for different game states (complex)
4. **Warn but allow** - Log warning, use first match

**Recommendation:** Warn but allow, use first match. Let users make mistakes.

---

## Part 6: Vibing with User Control Configs

### The Challenge

Users have their own game control settings:
- Remapped keyboard controls
- Different controller layouts
- Accessibility settings in game

Our bindings shouldn't conflict or confuse.

### Solutions

**Solution 1: Completely Separate Namespace**

External bindings are completely independent of game bindings.
- Game uses: WASD for movement, E for interact
- External uses: F1-F12 for accessibility features
- No overlap, no conflict

**Pros:** Simple, predictable
**Cons:** Limited keys available, user has to learn two systems

---

**Solution 2: Read Game Config**

External program reads game's control config file:

```python
def load_game_bindings():
    # Hades 2 stores settings somewhere (need to find path)
    config_path = find_hades_config()
    game_bindings = parse_game_config(config_path)

    # Avoid conflicts
    for our_binding in our_bindings:
        if our_binding in game_bindings:
            warn(f"Binding {our_binding} conflicts with game control")
```

**Pros:** Can warn about conflicts, could auto-remap
**Cons:** Need to reverse-engineer game config format, fragile

---

**Solution 3: Passthrough Mode**

External program can optionally pass inputs to game unchanged:

```python
def handle_input(event):
    if event matches our binding:
        send_command_to_lua(action)
        # DON'T pass to game
    else:
        # Let input go through to game normally
        pass  # Actually the default - we're just listening
```

This is actually the default behavior - we're listeners, not interceptors. The game still gets the input unless we explicitly block it.

**Note:** Some libraries (like `keyboard` in Python) can suppress inputs. We should NOT do this by default.

---

**Solution 4: Game State Awareness**

Only activate certain bindings based on game state:

```yaml
bindings:
  open_reward_menu:
    keyboard: tab
    only_when: in_gameplay  # Not in menus

  emergency_teleport:
    keyboard: tab
    only_when: in_menu  # Different action when in menu
```

Requires Lua to report current state back to external program.

**Pros:** Context-sensitive bindings
**Cons:** Added complexity, bidirectional communication needed

---

### Recommendation

Start with **Solution 1** (separate namespace):
- Use F-keys, numpad, or modifier combos
- Document clearly what bindings do
- No conflicts with game controls

Later, add **Solution 4** (state awareness) if needed for advanced features.

---

## Part 7: Available Actions Registry

The Lua side should define what actions are available:

```lua
-- In reload.lua or a new actions.lua

AccessibilityActions = {
    open_reward_menu = {
        description = "Open the rewards teleport menu",
        available_when = function()
            return CurrentRun and CurrentRun.Hero and not AreScreensActive()
        end,
        execute = function()
            OnAdvancedTooltipPress()
        end
    },

    open_door_menu = {
        description = "Open the door teleport menu",
        available_when = function()
            return CurrentRun and not AreScreensActive()
        end,
        execute = function()
            OnCodexPress()
        end
    },

    toggle_raycast = {
        description = "Toggle wall detection audio",
        available_when = function()
            return raycast ~= nil
        end,
        execute = function()
            if raycast and raycast.Toggle then
                raycast.Toggle()
            end
        end
    },

    announce_health = {
        description = "Speak current health",
        available_when = function()
            return CurrentRun and CurrentRun.Hero
        end,
        execute = function()
            local hp = CurrentRun.Hero.Health or 0
            local max = CurrentRun.Hero.MaxHealth or 0
            rom.tolk.output(hp .. " of " .. max .. " health", true)
        end
    },

    -- ... more actions
}

function ExecuteAction(actionName)
    local action = AccessibilityActions[actionName]
    if not action then
        rom.log.info("Unknown action: " .. actionName)
        return false
    end

    if not action.available_when() then
        rom.log.info("Action not available: " .. actionName)
        return false
    end

    local success, err = pcall(action.execute)
    if not success then
        rom.log.info("Action failed: " .. actionName .. " - " .. tostring(err))
        return false
    end

    return true
end
```

This registry:
- Documents available actions
- Validates when actions can run
- Provides consistent execution with error handling
- Makes it easy to add new actions

---

## Part 8: Communication Protocol

### Simple Protocol (Start Here)

**File: `accessibility_input.txt`**

External writes:
```
open_reward_menu
```

Lua reads, executes, clears file.

One command per line. Lua processes all lines, then truncates file.

---

### Structured Protocol (If Needed Later)

**File: `accessibility_input.json`**

```json
{"cmd": "open_reward_menu", "id": 1}
{"cmd": "announce_health", "id": 2}
```

**Response file: `accessibility_output.json`**

```json
{"id": 1, "status": "ok"}
{"id": 2, "status": "ok", "data": {"health": 150, "max": 200}}
```

Benefits:
- Can get responses
- Can include parameters
- Can track which commands succeeded

Drawbacks:
- More complex
- JSON parsing overhead

---

### Polling Implementation (Lua Side)

```lua
local INPUT_FILE = rom.path.combine(_PLUGIN.plugins_data_mod_folder_path, "accessibility_input.txt")

local function PollInputFile()
    -- Check if file exists and has content
    local file = io.open(INPUT_FILE, "r")
    if not file then return end

    local content = file:read("*all")
    file:close()

    if content == "" then return end

    -- Process each line as a command
    for line in content:gmatch("[^\r\n]+") do
        local action = line:match("^%s*(.-)%s*$")  -- trim whitespace
        if action ~= "" then
            ExecuteAction(action)
        end
    end

    -- Clear the file
    file = io.open(INPUT_FILE, "w")
    if file then file:close() end
end

-- Call this each frame or on a timer
-- Could hook into game's update loop or use a thread
```

---

## Part 9: Accessibility Features (External Side)

### Hold-to-Repeat

User holds a key, action fires repeatedly:

```python
class HoldToRepeat:
    def __init__(self, delay_ms=500, rate_ms=100):
        self.delay = delay_ms / 1000
        self.rate = rate_ms / 1000
        self.held_keys = {}  # key -> (action, start_time, last_fire_time)

    def key_down(self, key, action):
        now = time.time()
        self.held_keys[key] = {
            'action': action,
            'start': now,
            'last_fire': now,
            'fired_initial': True  # Fire immediately on press
        }
        return action  # Fire immediately

    def key_up(self, key):
        if key in self.held_keys:
            del self.held_keys[key]

    def tick(self):
        """Call this frequently (e.g., every 10ms). Returns actions to fire."""
        now = time.time()
        actions = []

        for key, data in self.held_keys.items():
            elapsed = now - data['start']

            # After initial delay, fire at repeat rate
            if elapsed >= self.delay:
                time_since_fire = now - data['last_fire']
                if time_since_fire >= self.rate:
                    actions.append(data['action'])
                    data['last_fire'] = now

        return actions
```

---

### Sticky Modifiers

For users who can't hold modifier keys:

```python
class StickyModifiers:
    def __init__(self):
        self.sticky = set()  # Currently "stuck" modifiers
        self.modifiers = {'ctrl', 'alt', 'shift'}

    def handle_key(self, key, pressed):
        if key in self.modifiers:
            if pressed:
                if key in self.sticky:
                    self.sticky.remove(key)  # Unstick
                else:
                    self.sticky.add(key)  # Stick
            return None  # Don't pass modifier through

        if pressed and self.sticky:
            # Apply sticky modifiers to this key
            result = '+'.join(sorted(self.sticky)) + '+' + key
            self.sticky.clear()  # Clear after use
            return result

        return key
```

---

### Input Macros

Sequence of actions from single input:

```yaml
macros:
  full_heal_sequence:
    trigger: ctrl+h
    actions:
      - open_reward_menu
      - delay: 100  # ms
      - teleport_to_health
      - delay: 500
      - close_menu
```

---

## Part 10: Implementation Roadmap

### Phase 1: Proof of Concept
- [ ] File-based communication working
- [ ] Keyboard input only
- [ ] 3-5 hardcoded bindings
- [ ] Basic action registry in Lua
- [ ] Polling in Lua game loop

### Phase 2: Configuration
- [ ] YAML/JSON config file
- [ ] User-editable bindings
- [ ] Config hot-reload
- [ ] Conflict detection

### Phase 3: Multi-Input
- [ ] Add controller support
- [ ] Add mouse button support
- [ ] Unified binding syntax
- [ ] Input normalization

### Phase 4: Accessibility Features
- [ ] Hold-to-repeat
- [ ] Sticky modifiers
- [ ] Adjustable timing
- [ ] Audio feedback for input confirmation

### Phase 5: Polish
- [ ] Upgrade to memory-mapped files if needed
- [ ] GUI config tool (optional)
- [ ] Documentation for users
- [ ] Packaging/distribution

---

## Part 11: Open Questions

1. **Does Return of Modding have socket support?**
   - Check `rom.*` namespace for networking
   - Would enable faster communication

2. **Where does Hades 2 store control settings?**
   - Could read to avoid conflicts
   - Location likely in AppData or Documents

3. **Can Lua hook into game's main loop reliably?**
   - Need consistent polling location
   - `thread` with `wait` seems to work for audio

4. **What actions should be exposed?**
   - Inventory
   - Menus
   - Combat assists
   - Information announcements
   - Navigation

5. **Should external program have a GUI?**
   - Tray icon at minimum
   - Config editor?
   - Status display?

---

## Appendix A: Quick Start Skeleton

### External Program (Python)

```python
# accessibility_input.py
import time
from pathlib import Path
from pynput import keyboard
import win32gui

INPUT_FILE = Path(r"path\to\accessibility_input.txt")

BINDINGS = {
    keyboard.Key.f5: "open_reward_menu",
    keyboard.Key.f6: "toggle_raycast",
    keyboard.Key.f7: "announce_health",
}

def is_hades_focused():
    title = win32gui.GetWindowText(win32gui.GetForegroundWindow())
    return "Hades II" in title

def send_command(action):
    with open(INPUT_FILE, 'a') as f:
        f.write(action + '\n')

def on_press(key):
    if not is_hades_focused():
        return

    action = BINDINGS.get(key)
    if action:
        send_command(action)

with keyboard.Listener(on_press=on_press) as listener:
    print("Accessibility input handler running...")
    print("Press Ctrl+C to exit")
    listener.join()
```

### Lua Side

```lua
-- In reload.lua

local INPUT_FILE = rom.path.combine(_PLUGIN.plugins_data_mod_folder_path, "accessibility_input.txt")

local function PollAccessibilityInput()
    local file = io.open(INPUT_FILE, "r")
    if not file then return end

    local content = file:read("*all")
    file:close()

    if content == "" then return end

    for action in content:gmatch("[^\r\n]+") do
        action = action:match("^%s*(.-)%s*$")
        if action == "open_reward_menu" then
            OnAdvancedTooltipPress()
        elseif action == "toggle_raycast" then
            if raycast and raycast.Toggle then raycast.Toggle() end
        elseif action == "announce_health" then
            if CurrentRun and CurrentRun.Hero then
                rom.tolk.output(CurrentRun.Hero.Health .. " health", true)
            end
        end
    end

    -- Clear file
    file = io.open(INPUT_FILE, "w")
    if file then file:close() end
end

-- Poll every 50ms
thread(function()
    while true do
        wait(0.05)
        pcall(PollAccessibilityInput)
    end
end)
```

---

## Appendix B: Resources

- pynput docs: https://pynput.readthedocs.io/
- inputs (controller): https://github.com/zeth/inputs
- pygame joystick: https://www.pygame.org/docs/ref/joystick.html
- Win32 focus detection: GetForegroundWindow API
- Memory-mapped files Python: `mmap` module
- LuaJIT FFI: https://luajit.org/ext_ffi.html
