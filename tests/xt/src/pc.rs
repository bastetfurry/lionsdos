// SPDX-License-Identifier: GPL-3.0-only
//! The XT that the tests and the web player share: an IBM 5160 with a
//! cycle-accurate 4.77 MHz 8088, 640 KB, CGA, speaker and one floppy drive,
//! running MartyPC's core.
use std::path::PathBuf;

use marty_common::types::joystick::ControllerLayout;
use marty_core::{
    coreconfig::CoreConfig, cpu_common::TraceMode, cpu_validator::ValidatorType,
    device_traits::videocard::VideoType, devices::keyboard::KeyboardType,
    machine::{ExecutionControl, ExecutionState, Machine, MachineBuilder, MachineRomEntry, MachineRomManifest, MachineState},
    machine_config::*, machine_types::*,
};

pub const CYCLES_PER_MS: u32 = 4773;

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

/// Power on with a disk in the drive. `drive`: 360k, 720k, 1.2m or 1.44m
pub fn power_on(bios: Vec<u8>, disk: Vec<u8>, drive: &str) -> (Machine, ExecutionControl) {
    let fd_type = match drive {
        "360k" => FloppyDriveType::Floppy360K,
        "720k" => FloppyDriveType::Floppy720K,
        "1.2m" => FloppyDriveType::Floppy12M,
        "1.44m" => FloppyDriveType::Floppy144M,
        _ => panic!("unknown drive type {drive}"),
    };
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
            typematic: true,
            typematic_delay: Some(500.0),
            typematic_rate: Some(100.0),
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
    machine
        .fdc()
        .as_mut()
        .expect("floppy controller")
        .load_image_from(0, disk, None, false)
        .expect("usable disk image");

    let mut exec = ExecutionControl::new();
    exec.set_state(ExecutionState::Running);
    (machine, exec)
}

pub fn run(machine: &mut Machine, exec: &mut ExecutionControl, ms: u32) {
    for _ in 0..ms {
        machine.run(CYCLES_PER_MS, exec);
        machine.frame_update();
    }
}
