// SPDX-License-Identifier: GPL-3.0-only
//! Headless XT for the test suite: an IBM 5160 with a cycle-accurate 4.77 MHz
//! 8088, 640 KB, CGA and one floppy drive, running MartyPC's core.
//!
//!     xt BIOS.ROM DISK.IMG 360k|720k|1.2m|1.44m
//!
//! Commands on stdin, one per line; each is answered on stdout:
//!     run MS          run for MS milliseconds of emulated time -> "ok"
//!     key CODE...     press and release keys together          -> "ok"
//!     peek ADDR LEN   read memory, hexadecimal arguments       -> hex bytes
use std::{
    env, fs,
    io::{self, BufRead, Write},
    path::PathBuf,
};

use marty_common::types::joystick::ControllerLayout;
use marty_core::{
    coreconfig::CoreConfig, cpu_common::TraceMode, cpu_validator::ValidatorType,
    device_traits::videocard::VideoType, devices::keyboard::{KeyboardModifiers, KeyboardType},
    keys::MartyKey,
    machine::{ExecutionControl, ExecutionState, Machine, MachineBuilder, MachineRomEntry, MachineRomManifest, MachineState},
    machine_config::*, machine_types::*,
};

const CYCLES_PER_MS: u32 = 4773;

struct Config;
#[rustfmt::skip]
impl CoreConfig for Config {
    fn get_base_dir(&self) -> PathBuf { PathBuf::from(".") }
    fn get_machine_type(&self) -> MachineType { MachineType::Ibm5160 }
    fn get_audio_enabled(&self) -> bool { false }
    fn get_machine_noroms(&self) -> bool { false }
    fn get_machine_turbo(&self) -> bool { false }
    fn get_keyboard_layout(&self) -> Option<String> { None }
    fn get_keyboard_debug(&self) -> bool { false }
    fn get_validator_type(&self) -> Option<ValidatorType> { None }
    fn get_validator_trace_file(&self) -> Option<PathBuf> { None }
    fn get_validator_baud(&self) -> Option<u32> { None }
    fn get_cpu_trace_mode(&self) -> Option<TraceMode> { None }
    fn get_cpu_dram_refresh_simulation(&self) -> bool { true }
    fn get_cpu_trace_on(&self) -> bool { false }
    fn get_cpu_trace_file(&self) -> Option<PathBuf> { None }
    fn get_title_hacks(&self) -> bool { false }
    fn get_patch_enabled(&self) -> bool { false }
    fn get_halt_behavior(&self) -> OnHaltBehavior { OnHaltBehavior::Continue }
    fn get_terminal_port(&self) -> Option<u16> { None }
    fn get_controller_layout(&self) -> Option<ControllerLayout> { None }
}

fn key(name: &str) -> Option<MartyKey> {
    use MartyKey::*;
    const LETTERS: [MartyKey; 26] = [
        KeyA, KeyB, KeyC, KeyD, KeyE, KeyF, KeyG, KeyH, KeyI, KeyJ, KeyK, KeyL, KeyM, KeyN, KeyO,
        KeyP, KeyQ, KeyR, KeyS, KeyT, KeyU, KeyV, KeyW, KeyX, KeyY, KeyZ,
    ];
    const DIGITS: [MartyKey; 10] =
        [Digit0, Digit1, Digit2, Digit3, Digit4, Digit5, Digit6, Digit7, Digit8, Digit9];
    // names follow QEMU's key codes, so tests work on both machines
    Some(match name {
        "ret" => Enter,
        "spc" => Space,
        "esc" => Escape,
        "shift" => ShiftLeft,
        "ctrl" => ControlLeft,
        "alt" => AltLeft,
        "backspace" => Backspace,
        "tab" => Tab,
        "dot" => Period,
        "comma" => Comma,
        "minus" => Minus,
        "equal" => Equal,
        "slash" => Slash,
        "backslash" => Backslash,
        "f1" => F1,
        "f3" => F3,
        "semicolon" => Semicolon,
        _ => match name.as_bytes() {
            [c @ b'a'..=b'z'] => LETTERS[(c - b'a') as usize],
            [c @ b'0'..=b'9'] => DIGITS[(c - b'0') as usize],
            _ => return Option::None,
        },
    })
}

fn run(machine: &mut Machine, exec: &mut ExecutionControl, ms: u32) {
    for _ in 0..ms {
        machine.run(CYCLES_PER_MS, exec);
        machine.frame_update();
    }
}

fn main() {
    let args: Vec<String> = env::args().collect();
    let [_, bios, image, drive] = &args[..] else {
        eprintln!("usage: xt BIOS.ROM DISK.IMG 360k|720k|1.2m|1.44m");
        std::process::exit(2);
    };
    let fd_type = match drive.as_str() {
        "360k" => FloppyDriveType::Floppy360K,
        "720k" => FloppyDriveType::Floppy720K,
        "1.2m" => FloppyDriveType::Floppy12M,
        "1.44m" => FloppyDriveType::Floppy144M,
        _ => panic!("unknown drive type {drive}"),
    };
    let bios = fs::read(bios).expect("BIOS image");
    let roms = MachineRomManifest {
        roms: vec![MachineRomEntry {
            name: "bios".into(),
            addr: 0x10_0000 - bios.len() as u32,
            repeat: 1,
            data: bios,
            ..Default::default()
        }],
        ..Default::default()
    };
    let config = MachineConfiguration {
        speaker: true,
        machine_type: MachineType::Ibm5160,
        keyboard: Some(KeyboardConfig {
            kb_type: KeyboardType::ModelF,
            layout: "US".into(),
            typematic: false,
            typematic_delay: None,
            typematic_rate: None,
        }),
        video: vec![VideoCardConfig { video_type: VideoType::CGA, video_subtype: None, dip_switch: None }],
        fdc: Some(FloppyControllerConfig {
            fdc_type: FdcType::IbmNec,
            drive: vec![FloppyDriveConfig { fd_type, image: None }],
        }),
        ..Default::default()
    };
    let mut machine = MachineBuilder::new()
        .with_core_config(Box::new(&Config))
        .with_machine_config(&config)
        .with_roms(roms)
        .build()
        .expect("machine");
    machine.change_state(MachineState::On);
    // the image is copied into memory, the file is never written
    let disk = fs::read(image).expect("disk image");
    machine
        .fdc()
        .as_mut()
        .expect("floppy controller")
        .load_image_from(0, disk, None, false)
        .expect("usable disk image");

    let mut exec = ExecutionControl::new();
    exec.set_state(ExecutionState::Running);
    for line in io::stdin().lock().lines() {
        let line = line.expect("stdin");
        let words: Vec<&str> = line.split_whitespace().collect();
        match words[..] {
            ["run", ms] => {
                run(&mut machine, &mut exec, ms.parse().expect("milliseconds"));
                println!("ok");
            }
            ["key", ref names @ ..] => {
                let keys: Vec<MartyKey> =
                    names.iter().map(|n| key(n).unwrap_or_else(|| panic!("unknown key {n}"))).collect();
                for k in &keys {
                    machine.key_press(*k, KeyboardModifiers::default());
                    run(&mut machine, &mut exec, 30);
                }
                for k in keys.iter().rev() {
                    machine.key_release(*k);
                    run(&mut machine, &mut exec, 30);
                }
                println!("ok");
            }
            ["peek", addr, len] => {
                let addr = usize::from_str_radix(addr, 16).expect("address");
                let len = usize::from_str_radix(len, 16).expect("length");
                let hex: String = (addr..addr + len)
                    .map(|a| format!("{:02x}", machine.bus().peek_u8(a).unwrap_or(0xFF)))
                    .collect();
                println!("{hex}");
            }
            _ => panic!("unknown command {line:?}"),
        }
        io::stdout().flush().expect("stdout");
    }
}
