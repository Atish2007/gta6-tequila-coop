# make-m1-input-patch.ps1 -- hunk 3: co-op input bridge in Tequila.
# Rebuilds the 4-hunk M1 base, adds the input bridge against REAL Tequila bytes,
# gates on compile + unit tests + pristine apply, then deploys. Upstream pristine.
$ErrorActionPreference = 'Stop'
$Project  = 'C:\Arshia\GTA VI Co-oP'
$Upstream = Join-Path $Project 'upstream\tequila'
$Work     = Join-Path $Project 'work\tequila-coop'
$Verify   = Join-Path $Project 'work\patch-verify'
$Patch    = Join-Path $Project 'patches\tequila-0.8.2-coop.patch'
$Run      = Join-Path $Project 'run\tequila-coop'
$Pin      = 'dc9231d5cbbde13a357e1c938f038ff3d7272c9a'
$OldHost  = '8E69ED1CC2F35C409E9BECAA1D4C2C2AE307BC431C8F5D67DE2FD00FFC6C95DF'
$stamp    = Get-Date -Format 'yyyyMMdd-HHmmss'

# ---- 0) base: regenerate the verified 4-hunk M1 worktree ----
Write-Host '[0/6] regenerating M1 base (4 hunks)...'
& powershell -NoProfile -ExecutionPolicy Bypass -File (Join-Path $Project 'scripts\make-m1-patch.ps1')
if ($LASTEXITCODE) { throw 'M1 base regeneration failed' }

function Get-Eol([string]$t) { if ($t.Contains("`r`n")) { "`r`n" } else { "`n" } }
function Norm([string]$t, [string]$eol) { ($t -replace "`r`n", "`n") -replace "`n", $eol }
function Replace-Once([string]$path, [string]$old, [string]$new, [string]$what) {
    $raw = [System.IO.File]::ReadAllText($path)
    $n = ([regex]::Matches($raw, [regex]::Escape($old))).Count
    if ($n -ne 1) { throw "anchor '$what' found $n time(s) in $path - stopping" }
    [System.IO.File]::WriteAllText($path, $raw.Replace($old, $new), (New-Object System.Text.UTF8Encoding($false)))
}

# ---- 1) new module: coop_input.rs ----
Write-Host '[1/6] writing gameinput/coop_input.rs...'
$giDir = Join-Path $Work 'crates\larp-hle\src\modules\gameinput'
$ci = @'
//! In-process input page shared with the co-op plugin. The host owns the
//! hardware snapshot; the plugin chooses which source the title sees (P1).
//! Contract (bytes verified against the plugin): 96-byte page at a reserved
//! address, magic "COOP", version 1, seqlock sequence, route codes
//! 0=legacy 1=Keyboard 2=Muted 3..6=Controller 1..4.

use super::{PadState, PADS};
use std::sync::atomic::{AtomicU32, AtomicU64, Ordering};
use std::sync::LazyLock;

#[cfg(windows)]
const ADDRESS: usize = 0x5A52_434F_0000;
#[cfg(windows)]
const MAGIC: u32 = 0x504F_4F43;

fn enabled() -> bool {
    std::env::var_os("TEQUILA_COOP").as_deref() == Some("1".as_ref())
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub(super) enum Route {
    Keyboard,
    Muted,
    Controller(usize),
}

impl Route {
    fn decode(value: u32) -> Option<Self> {
        match value {
            1 => Some(Self::Keyboard),
            2 => Some(Self::Muted),
            3..=6 => Some(Self::Controller((value - 3) as usize)),
            _ => None,
        }
    }

    pub(super) fn apply(self, pads: &mut [Option<PadState>; PADS]) {
        let reading = match self {
            Self::Controller(slot) => pads[slot],
            Self::Keyboard | Self::Muted => None,
        };
        // Preserve the title's device even during a reassignment or disconnect.
        *pads = [Some(reading.unwrap_or_default()), None, None, None];
    }
}

#[repr(C)]
struct PadReading {
    buttons_and_sticks: AtomicU64,
    look: AtomicU32,
}

#[repr(C)]
struct Page {
    magic: AtomicU32,
    version: AtomicU32,
    route: AtomicU32,
    sequence: AtomicU32,
    connected: AtomicU32,
    pads: [PadReading; PADS],
    camera_route: AtomicU32,
    passenger_combat: AtomicU32,
}

const _: () = {
    assert!(std::mem::size_of::<Page>() == 96);
    assert!(std::mem::offset_of!(Page, pads) == 24);
    assert!(std::mem::offset_of!(Page, camera_route) == 88);
    assert!(std::mem::offset_of!(Page, passenger_combat) == 92);
};

static PAGE: LazyLock<Option<&'static Page>> = LazyLock::new(map);

#[cfg(windows)]
fn map() -> Option<&'static Page> {
    use windows_sys::Win32::System::Memory::{
        VirtualAlloc, MEM_COMMIT, MEM_RESERVE, PAGE_READWRITE,
    };
    if !enabled() {
        return None;
    }
    // SAFETY: the address is a reserved convention shared with the plugin.
    // VirtualAlloc fails if occupied. The page lives for the process and holds
    // only aligned atomic integers.
    let page = unsafe {
        VirtualAlloc(ADDRESS as *const _, 4096, MEM_RESERVE | MEM_COMMIT, PAGE_READWRITE)
    };
    if page as usize != ADDRESS {
        tracing::warn!("COOP input: shared page address occupied; bridge unavailable");
        return None;
    }
    // SAFETY: the newly committed page is writable and zero-initialized.
    let page = unsafe { &*page.cast::<Page>() };
    page.version.store(1, Ordering::Relaxed);
    page.magic.store(MAGIC, Ordering::Release);
    tracing::info!("COOP input: shared page ready at {ADDRESS:#x}");
    Some(page)
}

#[cfg(not(windows))]
fn map() -> Option<&'static Page> {
    None
}

pub(super) fn route() -> Option<Route> {
    Route::decode((*PAGE)?.route.load(Ordering::Acquire))
}

pub(super) fn camera_route() -> Option<Route> {
    Route::decode((*PAGE)?.camera_route.load(Ordering::Acquire))
}

pub(super) fn effective_camera_route() -> Option<Route> {
    camera_route().or_else(route)
}

pub(super) fn passenger_combat() -> bool {
    (*PAGE).is_some_and(|p| p.passenger_combat.load(Ordering::Acquire) != 0)
}

/// Mouse look may stay captured only while the keyboard owns the camera.
pub(super) fn allow_mouse_look() -> bool {
    !enabled() || effective_camera_route().is_none_or(|r| r == Route::Keyboard)
}

fn pack(pad: PadState) -> (u64, u32) {
    let stick = |v: f32| (v.clamp(-1.0, 1.0) * 32767.0).round() as i16 as u16;
    let trigger = |v: f32| (v.clamp(0.0, 1.0) * 255.0).round() as u8;
    let combined = u64::from(pad.buttons & 0xFFFF)
        | (u64::from(trigger(pad.left_trigger)) << 16)
        | (u64::from(trigger(pad.right_trigger)) << 24)
        | (u64::from(stick(pad.left_x)) << 32)
        | (u64::from(stick(pad.left_y)) << 48);
    let look = u32::from(stick(pad.right_x)) | (u32::from(stick(pad.right_y)) << 16);
    (combined, look)
}

/// Publish every raw pad (seqlock), then read the plugin's routing choice.
pub(super) fn exchange(pads: &[Option<PadState>; PADS]) -> (Option<Route>, Option<Route>) {
    let Some(page) = *PAGE else { return (None, None) };
    page.sequence.fetch_add(1, Ordering::SeqCst);
    let mut connected = 0;
    for (index, pad) in pads.iter().enumerate() {
        if let Some(pad) = pad {
            connected |= 1 << index;
            let (combined, look) = pack(*pad);
            page.pads[index].buttons_and_sticks.store(combined, Ordering::SeqCst);
            page.pads[index].look.store(look, Ordering::SeqCst);
        }
    }
    page.connected.store(connected, Ordering::SeqCst);
    page.sequence.fetch_add(1, Ordering::SeqCst);
    (
        Route::decode(page.route.load(Ordering::Acquire)),
        Route::decode(page.camera_route.load(Ordering::Acquire)),
    )
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn exposes_only_the_selected_source_on_the_title_slot() {
        let main = PadState { buttons: 4, ..Default::default() };
        let other = PadState { buttons: 32, ..Default::default() };
        let host = [Some(main), None, Some(other), None];
        let mut pads = host;
        Route::Controller(2).apply(&mut pads);
        assert_eq!(pads, [Some(other), None, None, None]);
        for route in [Route::Keyboard, Route::Muted, Route::Controller(3)] {
            let mut pads = host;
            route.apply(&mut pads);
            assert_eq!(pads, [Some(PadState::default()), None, None, None]);
        }
    }

    #[test]
    fn serializes_the_gamepad_protocol() {
        let reading = PadState {
            buttons: 0x1020,
            left_trigger: 1.0,
            left_x: -1.0,
            right_y: 1.0,
            ..Default::default()
        };
        assert_eq!(pack(reading), (0x0000_8001_00ff_1020, 0x7fff_0000));
        assert_eq!(Route::decode(0), None);
        assert_eq!(Route::decode(6), Some(Route::Controller(3)));
        assert_eq!(Route::decode(7), None);
    }
}
'@
$eolCi = Get-Eol ([System.IO.File]::ReadAllText((Join-Path $giDir 'mnk.rs')))
[System.IO.File]::WriteAllText((Join-Path $giDir 'coop_input.rs'), (Norm $ci $eolCi), (New-Object System.Text.UTF8Encoding($false)))

# ---- 2) gameinput.rs: helpers + poll integration ----
Write-Host '[2/6] editing gameinput.rs (helpers + poll)...'
$gi = Join-Path $Work 'crates\larp-hle\src\modules\gameinput.rs'
$rawGi = [System.IO.File]::ReadAllText($gi)
$eol = Get-Eol $rawGi

$anchorEnum = Norm @'
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
enum MotorTarget {
    Host(usize),
    Hid(u64),
}
'@ $eol
$helpers = Norm @'

mod coop_input;

fn coop_enabled() -> bool {
    static ENABLED: LazyLock<bool> =
        LazyLock::new(|| std::env::var_os("TEQUILA_COOP").as_deref() == Some("1".as_ref()));
    *ENABLED
}

// XInput bits used by the co-op filter, named locally so this block stands alone.
const COOP_A: u32 = 0x1000;
const COOP_B: u32 = 0x2000;
const COOP_Y: u32 = 0x8000;
const COOP_R3: u32 = 0x0080;
// A|B|dpad|LB|RB: masked while the co-op menu owns navigation.
const COOP_MENU_MASK: u32 = 0x330F;

// Preserve each live connection's logical slot across report reordering.
// The hub is a process singleton, so one static slot table serves every poll.
#[derive(Default)]
struct CoopSlots([Option<MotorTarget>; PADS]);

static COOP_SLOTS: Mutex<CoopSlots> = Mutex::new(CoopSlots([None; PADS]));
static COOP_BOARDING: Mutex<BoardingButton> = Mutex::new(BoardingButton { held: false, consumed: false });

impl CoopSlots {
    fn sample(
        &mut self,
        host: &[Option<PadState>; PADS],
        reports: &[(u64, PadState)],
    ) -> [Option<PadState>; PADS] {
        let previous = self.0;
        let sources = host.iter().enumerate()
            .filter_map(|(i, pad)| pad.map(|p| (MotorTarget::Host(i), p)))
            .chain(reports.iter().map(|&(id, p)| (MotorTarget::Hid(id), p)));
        for source in &mut self.0 {
            if !sources.clone().any(|(id, _)| Some(id) == *source) {
                *source = None;
            }
        }
        let mut pads = [None; PADS];
        for (id, pad) in sources {
            let slot = self.0.iter().position(|s| *s == Some(id))
                .or_else(|| self.0.iter().position(Option::is_none));
            if let Some(i) = slot {
                self.0[i] = Some(id);
                pads[i] = Some(pad);
            }
        }
        if self.0 != previous {
            tracing::info!("COOP slots (Controller 1..4): {:?}", self.0);
        }
        pads
    }

    fn route(&self, pads: &mut [Option<PadState>; PADS], route: Option<coop_input::Route>,
             cam_route: Option<coop_input::Route>, targets: &mut Vec<MotorTarget>) {
        use coop_input::Route;
        targets.clear();
        let target = match route {
            Some(Route::Controller(i)) => self.0[i],
            Some(Route::Keyboard | Route::Muted) => None,
            None => self.0.iter().flatten().copied().next(),
        };
        targets.extend(target);
        if let Some(Route::Controller(slot)) = cam_route
            && let Some(driver) = self.0[slot]
            && !targets.contains(&driver)
        {
            targets.push(driver);
        }
        if let Some(route) = route {
            route.apply(pads);
        }
    }
}

// Only filter P1 after routing and keyboard mapping. The plugin still receives
// each physical pad unchanged for menu navigation and independent clone input.
#[derive(Default)]
struct BoardingButton {
    held: bool,
    consumed: bool,
}

fn coop_gameplay(pad: &mut PadState, button: &mut BoardingButton, redirect: bool, menu: bool) -> bool {
    let down = pad.buttons & COOP_Y != 0;
    let pressed = down && !button.held;
    button.held = down;
    button.consumed = down && (button.consumed || redirect);
    if button.consumed {
        pad.buttons &= !COOP_Y;
    }
    if menu {
        pad.buttons &= !COOP_MENU_MASK;
    }
    redirect && pressed
}

/// Runs after hotkeys_and_menu: isolates P1 from every unselected source.
/// Esc/P still pause; the driver's camera keeps look axes + R3 only; the co-op
/// menu owns navigation buttons; passenger combat never leaks triggers.
fn coop_post_filter(
    mut pad: PadState,
    mut keys: Vec<KeyState>,
    route: Option<coop_input::Route>,
    cam_route: Option<coop_input::Route>,
    raw_pads: &[Option<PadState>; PADS],
) -> (PadState, Vec<KeyState>) {
    let menu = std::env::var_os("LARP_COOP_MENU_OPEN").as_deref() == Some("1".as_ref());
    let pad_only = route.is_some_and(|r| r != coop_input::Route::Keyboard);
    if pad_only || menu {
        if keys.iter().any(|k| matches!(k.virtual_key, 0x1b | 0x50)) {
            pad.buttons |= MENU;
        }
        if cam_route == Some(coop_input::Route::Keyboard)
            && keys.iter().any(|k| k.virtual_key == b'C')
        {
            pad.buttons |= COOP_R3;
        }
        keys.clear();
    }
    if coop_input::passenger_combat() {
        pad.left_trigger = 0.0;
        pad.right_trigger = 0.0;
        keys.retain(|k| !matches!(k.virtual_key, 0x01 | 0x02));
    }
    if let Some(cam) = cam_route {
        pad.buttons &= !COOP_R3;
        match cam {
            coop_input::Route::Controller(slot) => {
                let src = raw_pads.get(slot).and_then(|p| *p).unwrap_or_default();
                pad.right_x = src.right_x;
                pad.right_y = src.right_y;
                if src.buttons & COOP_R3 != 0 {
                    pad.buttons |= COOP_R3;
                }
            }
            // Keyboard camera: mouse look flows through mnk::sample (keys cleared
            // above, so no driving keys reach the title).
            coop_input::Route::Keyboard => {}
            coop_input::Route::Muted => {
                pad.right_x = 0.0;
                pad.right_y = 0.0;
            }
        }
    }
    let redirect = std::env::var_os("LARP_COOP_PASSENGER_REDIRECT").as_deref() == Some("1".as_ref());
    if coop_gameplay(&mut pad, &mut lock(&COOP_BOARDING), redirect, menu) {
        // SAFETY: Windows supports process environment changes across threads.
        unsafe { std::env::set_var("LARP_COOP_PASSENGER_REQUEST", "1") };
    }
    (pad, keys)
}

#[cfg(test)]
mod coop_tests {
    use super::*;

    #[test]
    fn coop_slots_stay_stable_across_report_reordering() {
        let a = PadState { left_x: -1.0, buttons: COOP_A, ..Default::default() };
        let b = PadState { left_x: 1.0, buttons: COOP_B, ..Default::default() };
        let mut slots = CoopSlots::default();
        let empty = [None; PADS];
        slots.sample(&empty, &[(42, a), (57, b)]);
        let both = slots.sample(&empty, &[(57, b), (42, a)]);
        assert_eq!(both, [Some(a), Some(b), None, None]);
        assert_eq!(slots.sample(&empty, &[(57, b)]), [None, Some(b), None, None]);
        assert_eq!(slots.sample(&empty, &[(57, b), (77, a)]), both);
    }

    #[test]
    fn coop_route_isolates_simultaneous_pads_and_motor_targets() {
        use coop_input::Route::*;
        use MotorTarget::*;
        let a = PadState { left_x: -1.0, buttons: COOP_A, ..Default::default() };
        let b = PadState { left_x: 1.0, buttons: COOP_B, ..Default::default() };
        let mut slots = CoopSlots::default();
        let mut targets = Vec::new();
        let empty = [None; PADS];
        slots.sample(&empty, &[(42, a), (57, b)]);
        let both = slots.sample(&empty, &[(57, b), (42, a)]);
        for (route, expected, motor) in [
            (Controller(0), a, Some(Hid(42))),
            (Controller(1), b, Some(Hid(57))),
            (Controller(2), PadState::default(), None),
            (Muted, PadState::default(), None),
            (Keyboard, PadState::default(), None),
        ] {
            let mut pads = both;
            slots.route(&mut pads, Some(route), None, &mut targets);
            assert_eq!(joined_input(playstation::Mode::Both, &pads, None), expected);
            assert_eq!(targets, motor.into_iter().collect::<Vec<_>>());
        }
    }

    #[test]
    fn coop_driver_camera_routes_only_look_and_r3() {
        let p1 = PadState { left_x: 0.5, right_x: -0.9, buttons: COOP_A | COOP_R3, ..Default::default() };
        let driver = PadState { right_x: 0.75, right_y: -0.25, buttons: MENU | VIEW | COOP_B | COOP_R3, ..Default::default() };
        let raw = [Some(p1), Some(driver), None, None];
        let (gameplay, keys) = coop_post_filter(p1, Vec::new(),
            Some(coop_input::Route::Controller(0)), Some(coop_input::Route::Controller(1)), &raw);
        assert_eq!(gameplay.left_x, 0.5);
        assert_eq!((gameplay.right_x, gameplay.right_y), (0.75, -0.25));
        assert_eq!(gameplay.buttons, COOP_A | COOP_R3);
        assert!(keys.is_empty());
    }

    #[test]
    fn coop_keyboard_cannot_move_a_controller_p1_but_esc_pauses() {
        let pad = PadState { buttons: COOP_A, ..Default::default() };
        let keys = vec![b'W', 0x1b].into_iter()
            .map(|virtual_key| KeyState { virtual_key, ..Default::default() }).collect();
        let (out, keys) = coop_post_filter(pad, keys,
            Some(coop_input::Route::Controller(0)), None, &[Some(pad), None, None, None]);
        assert!(keys.is_empty());
        assert_eq!(out.buttons, COOP_A | MENU);
        let (out, keys) = coop_post_filter(pad, vec![KeyState { virtual_key: b'W', ..Default::default() }],
            Some(coop_input::Route::Keyboard), None, &[Some(pad), None, None, None]);
        assert_eq!(keys.len(), 1);
        assert_eq!(out.buttons, COOP_A);
    }

    #[test]
    fn coop_board_once_and_keep_movement_live() {
        let mut held = BoardingButton::default();
        for (redirect, down, expected) in [(false,true,false), (true,true,false), (true,false,false),
                                           (true,true,true), (true,true,false), (false,false,false)] {
            let mut p = PadState { left_y: 0.8, buttons: COOP_A | if down { COOP_Y } else { 0 }, ..Default::default() };
            assert_eq!(coop_gameplay(&mut p, &mut held, redirect, true), expected);
            assert_eq!(p.buttons, if down && !redirect { COOP_Y } else { 0 });
            assert_eq!(p.left_y, 0.8);
        }
    }
}
'@ $eol
Replace-Once $gi $anchorEnum ($anchorEnum + $helpers) 'MotorTarget enum'

$oldPoll = Norm @'
        stats::poll_begins();
        let mode = playstation::mode();
        let (mut pads, host_ids, ps_slots, keys, scripted, script_b) = {
            let asked = Instant::now();
            let mut source = lock(&self.source);
            let wait = asked.elapsed();
            let samples: [_; PADS] = std::array::from_fn(|slot| source.pad(slot));
            let pads = samples.map(|sample| sample.map(|(pad, _)| pad));
            let host_ids = samples.map(|sample| sample.map_or(0, |(_, id)| id));
            let ps_slots: [bool; PADS] = std::array::from_fn(|slot| source.pad_is_playstation(slot));
            let mut scripted = pads[0];
            let script_b = source.apply_script(&mut scripted);
            let typed = Instant::now();
            let keys = source.keys();
            stats::poll_host(wait, typed.elapsed());
            (pads, host_ids, ps_slots, keys, scripted, script_b)
        };
        auto.sample_into(mode, &pads, &ps_slots, reports, playstation::pads_into);
        {
            let mut targets = lock(&self.motor_targets);
            if mode == playstation::Mode::Native {
                let was_native = matches!(targets.first(), Some(MotorTarget::Hid(_)));
                let active = !reports.is_empty();
                if was_native != active {
                    tracing::info!(active, "native PlayStation input");
                }
            }
            auto.motor_targets(mode, &pads, reports, &mut targets);
        }
        let activity = host_activity(&pads, &ps_slots);
        let physical_zero = pads[0];
        pads[0] = scripted;
        let mut hid = reports.first().copied();
        let hid_ps_pad = hid.map(|(_, pad)| pad);
        let activity = select_host_pads(mode, &mut pads, activity, hid_ps_pad);
        if let Some(input) = activity {
            note_input(input);
            menumouse::on_pad_activity();
            if !HOST_PAD_USED.load(Ordering::Relaxed) {
                HOST_PAD_USED.store(true, Ordering::Relaxed);
                tracing::debug!(?input, "input: a pad is in use, keyboard fallback disabled");
            }
        }
        let sampled = now();
        stats::host_pads(&pads, sampled);
        #[cfg(feature = "diagnostics")]
        let keys = record_keys(keys);
        let chord = chords.is_some_and(|c| c.poll(&mut pads, host_ids, hid.as_mut(), sampled));
        let host_pad = joined_input(mode, &pads, hid.map(|(_, pad)| pad));
        let back = if host_pad.buttons & B != 0 {
            menu_back(&pads, host_ids, hid, physical_zero, script_b)
        } else {
            Default::default()
        };
        let (pad, keys) = hotkeys_and_menu(host_pad, keys, back, chord);
        let events = self.state().poll(&self.devices, pad, keys);
        stats::polled();
        self.deliver(events);
'@ $eol
$newPoll = Norm @'
        stats::poll_begins();
        let coop = coop_enabled();
        let mode = if coop { playstation::Mode::Both } else { playstation::mode() };
        let (mut pads, mut host_ids, mut ps_slots, keys, scripted, script_b) = {
            let asked = Instant::now();
            let mut source = lock(&self.source);
            let wait = asked.elapsed();
            let samples: [_; PADS] = std::array::from_fn(|slot| source.pad(slot));
            let pads = samples.map(|sample| sample.map(|(pad, _)| pad));
            let host_ids = samples.map(|sample| sample.map_or(0, |(_, id)| id));
            let ps_slots: [bool; PADS] = std::array::from_fn(|slot| source.pad_is_playstation(slot));
            let mut scripted = pads[0];
            let script_b = source.apply_script(&mut scripted);
            let typed = Instant::now();
            let keys = source.keys();
            stats::poll_host(wait, typed.elapsed());
            (pads, host_ids, ps_slots, keys, scripted, script_b)
        };
        auto.sample_into(mode, &pads, &ps_slots, reports, playstation::pads_into);
        let mut route = None;
        let mut cam_route = None;
        let mut raw_pads = [None; PADS];
        if coop {
            let mut slots = lock(&COOP_SLOTS);
            pads = slots.sample(&pads, reports);
            raw_pads = pads;
            // HID is now represented in pads. Never merge the first report back into P1.
            reports.clear();
            (route, cam_route) = coop_input::exchange(&pads);
            let source = |i: usize| match route {
                Some(coop_input::Route::Controller(slot)) if i == 0 => slots.0[slot],
                None => slots.0[i],
                _ => None,
            };
            host_ids = std::array::from_fn(|i| match source(i) {
                Some(MotorTarget::Host(j)) => host_ids[j],
                Some(MotorTarget::Hid(id)) => id as u32,
                None => 0,
            });
            ps_slots = std::array::from_fn(|i| match source(i) {
                Some(MotorTarget::Host(j)) => ps_slots[j],
                Some(MotorTarget::Hid(_)) => true,
                None => false,
            });
            static LAST: std::sync::atomic::AtomicU32 = std::sync::atomic::AtomicU32::new(u32::MAX);
            let mask = pads.iter().enumerate().fold(0u32, |m, (i, p)| m | (u32::from(p.is_some()) << i));
            let selected = match route {
                None => 0,
                Some(coop_input::Route::Keyboard) => 1,
                Some(coop_input::Route::Muted) => 2,
                Some(coop_input::Route::Controller(i)) => 3 + i as u32,
            };
            let packed = (selected << 8) | mask;
            if LAST.swap(packed, Ordering::Relaxed) != packed {
                tracing::info!("COOP input: connected={mask:04b} P1={route:?}");
            }
            let mut targets = lock(&self.motor_targets);
            slots.route(&mut pads, route, cam_route, &mut targets);
        } else {
            let mut targets = lock(&self.motor_targets);
            if mode == playstation::Mode::Native {
                let was_native = matches!(targets.first(), Some(MotorTarget::Hid(_)));
                let active = !reports.is_empty();
                if was_native != active {
                    tracing::info!(active, "native PlayStation input");
                }
            }
            auto.motor_targets(mode, &pads, reports, &mut targets);
        }
        let activity = host_activity(&pads, &ps_slots);
        let physical_zero = pads[0];
        // The script sample still contains physical slot zero, which may belong to a clone.
        if !coop {
            pads[0] = scripted;
        }
        let mut hid = reports.first().copied();
        let hid_ps_pad = hid.map(|(_, pad)| pad);
        let activity = select_host_pads(mode, &mut pads, activity, hid_ps_pad);
        if let Some(input) = activity {
            note_input(input);
            menumouse::on_pad_activity();
            if !HOST_PAD_USED.load(Ordering::Relaxed) {
                HOST_PAD_USED.store(true, Ordering::Relaxed);
                tracing::debug!(?input, "input: a pad is in use, keyboard fallback disabled");
            }
        }
        let sampled = now();
        stats::host_pads(&pads, sampled);
        #[cfg(feature = "diagnostics")]
        let keys = record_keys(keys);
        let chord = chords.is_some_and(|c| c.poll(&mut pads, host_ids, hid.as_mut(), sampled));
        let host_pad = joined_input(mode, &pads, hid.map(|(_, pad)| pad));
        let back = if host_pad.buttons & B != 0 {
            menu_back(&pads, host_ids, hid, physical_zero, script_b)
        } else {
            Default::default()
        };
        let (pad, keys) = hotkeys_and_menu(host_pad, keys, back, chord);
        let (pad, keys) = if coop {
            coop_post_filter(pad, keys, route, cam_route, &raw_pads)
        } else {
            (pad, keys)
        };
        let events = self.state().poll(&self.devices, pad, keys);
        stats::polled();
        self.deliver(events);
'@ $eol
Replace-Once $gi $oldPoll $newPoll 'Hub::poll body'

# ---- 3) mnk.rs: four guarded edits ----
Write-Host '[3/6] editing mnk.rs (mouse-look gate, native actions, F8)...'
$mnk = Join-Path $giDir 'mnk.rs'
Replace-Once $mnk '    load_bindings().is_some_and(|b| b.native_actions.enabled)' @'
    !super::coop_input::route().is_some_and(|r| r != super::coop_input::Route::Keyboard)
        && load_bindings().is_some_and(|b| b.native_actions.enabled)
'@.Replace("`r`n","`n").Replace("`n", $eol) 'native_actions_enabled'

# native_eligible: transform the single matching line, whatever its exact tail is.
$mraw = [System.IO.File]::ReadAllText($mnk)
$mlines = $mraw -split "`r?`n"
$idx = @(); for ($i=0; $i -lt $mlines.Count; $i++) { if ($mlines[$i].Contains('let native_eligible = crate::mouselook::installed()')) { $idx += $i } }
if ($idx.Count -ne 1) { throw "native_eligible anchor found $($idx.Count) time(s)" }
$line = $mlines[$idx[0]]
if (-not $line.TrimEnd().EndsWith(';')) { throw "native_eligible line does not end with ';': $line" }
$mlines[$idx[0]] = $line.TrimEnd().Substring(0, $line.TrimEnd().Length - 1) + ' && super::coop_input::allow_mouse_look();'
[System.IO.File]::WriteAllText($mnk, ($mlines -join $eol), (New-Object System.Text.UTF8Encoding($false)))

Replace-Once $mnk 'let positional_stick = pos_mode != 0;' 'let positional_stick = super::coop_input::allow_mouse_look() && pos_mode != 0;' 'positional_stick'
Replace-Once $mnk '0x77 /* VK_F8 */ if crate::vehicle::auto_center_hook_active() => {' '0x77 /* VK_F8 */ if !super::coop_enabled() && crate::vehicle::auto_center_hook_active() => {' 'F8 reservation'

# ---- 4) regenerate combined patch + pristine verify ----
Write-Host '[4/6] regenerating combined patch (7 files) + pristine verify...'
git -C $Work add -A
git -C $Work diff --cached --output="$Patch"
if ($LASTEXITCODE -or -not (Test-Path -LiteralPath $Patch)) { throw 'git diff --cached failed' }
Write-Host ("  patch: {0} bytes" -f (Get-Item -LiteralPath $Patch).Length)
if (Test-Path -LiteralPath $Verify) { Remove-Item -LiteralPath $Verify -Recurse -Force }
git -C $Upstream worktree prune
git -C $Upstream worktree add --detach $Verify $Pin
if ($LASTEXITCODE) { throw 'verify worktree failed' }
git -C $Verify apply --check --whitespace=error-all "$Patch"
if ($LASTEXITCODE) { throw 'patch failed --check on pristine tree' }
git -C $Upstream worktree remove --force $Verify
Write-Host '  [PASS] applies to pristine'

# ---- 5) build + unit-test gate ----
Write-Host '[5/6] building host...'
Push-Location $Work
try {
    $env:TEQUILA_BUILD_ID = '0.8.2-coop'
    $env:RUSTFLAGS = '-C target-cpu=x86-64-v3'
    $env:CARGO_PROFILE_RELEASE_LTO = 'fat'
    $env:CARGO_PROFILE_RELEASE_CODEGEN_UNITS = '1'
    $prev = $ErrorActionPreference; $ErrorActionPreference = 'Continue'
    cargo build --release --locked -p larp --bin tequila 2>&1 | Tee-Object -FilePath (Join-Path $Project 'build-m1c.log')
    $rc = $LASTEXITCODE
    if ($rc) { $ErrorActionPreference = $prev; throw "build failed ($rc) - send build-m1c.log tail" }
    Write-Host '  running co-op unit tests...'
    cargo test -p larp-hle --lib coop 2>&1 | Tee-Object -FilePath (Join-Path $Project 'test-m1c.log')
    $rc = $LASTEXITCODE
    $ErrorActionPreference = $prev
    if ($rc) { throw "unit tests failed ($rc) - NOT deploying - send test-m1c.log" }
} finally { Pop-Location }

# ---- 6) deploy + probe hash ----
Write-Host '[6/6] deploying...'
$built = Join-Path $Work 'target\release\tequila.exe'
$newHash = (Get-FileHash -LiteralPath $built -Algorithm SHA256).Hash
$bk = Join-Path $Project "backup\host-$stamp"
New-Item -ItemType Directory -Force -Path $bk | Out-Null
Copy-Item -LiteralPath (Join-Path $Run 'tequila-coop.exe') -Destination $bk -Force
Copy-Item -LiteralPath $built -Destination (Join-Path $Run 'tequila-coop.exe') -Force
$probe = Join-Path $Project 'scripts\Play-Coop-Probe.ps1'
$ps = [System.IO.File]::ReadAllText($probe)
$n = ([regex]::Matches($ps, [regex]::Escape($OldHost))).Count
if ($n -eq 1) {
    [System.IO.File]::WriteAllText($probe, $ps.Replace($OldHost, $newHash), [System.Text.UTF8Encoding]::new($false))
    Write-Host '  [OK] probe hash updated'
} else { Write-Host "  [WARN] old host hash found $n time(s) in probe - set manually: $newHash" }
Add-Content -LiteralPath (Join-Path $Project 'docs\PROVENANCE-NOTES.md') -Encoding UTF8 -Value @"

## Host hunk 3 - co-op input bridge ($stamp)
- patches/tequila-0.8.2-coop.patch now 7 files: +gameinput/coop_input.rs (96-byte shared page,
  TEQUILA_COOP gate), gameinput.rs (CoopSlots, routing, post-filter, tests), mnk.rs (mouse-look
  gate, native-actions gate, F8 released for the co-op menu).
- Unit tests: cargo test -p larp-hle --lib coop passed before deploy.
- New tequila-coop.exe sha256: $newHash (previous backed up at backup/host-$stamp).
"@
Write-Host ''
Write-Host "NEW HOST SHA256: $newHash"
Write-Host 'NEXT: Play-Coop-Probe.ps1 -WithPlugin, then assign P1 in the co-op menu.'