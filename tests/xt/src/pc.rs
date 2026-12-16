// SPDX-License-Identifier: GPL-3.0-only
//! The XT that the tests and the web player share: an IBM 5160 with a
//! cycle-accurate 4.77 MHz 8088, 640 KB, CGA, speaker and either one
//! floppy drive or an XT-IDE hard disk, running MartyPC's core.
use std::{
    cell::RefCell,
    collections::BTreeSet,
    io::{Error, ErrorKind, Read, Result, Seek, SeekFrom, Write},
    path::PathBuf,
    rc::Rc,
};

use marty_common::types::joystick::ControllerLayout;
use marty_core::{
    coreconfig::CoreConfig, cpu_common::TraceMode, cpu_validator::ValidatorType,
    device_traits::videocard::VideoType, devices::keyboard::KeyboardType,
    machine::{ExecutionControl, ExecutionState, Machine, MachineBuilder, MachineRomEntry, MachineRomManifest, MachineState},
    machine_config::*, machine_types::*, vhd::VirtualHardDisk,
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

/// Contents of a hard disk and the sectors written since the last look.
pub struct HardDisk {
    pub data: Vec<u8>,
    pub written: BTreeSet<u32>,
}

/// The emulator's end of it: a VHD file, that is, the disk and a footer
struct VhdFile {
    disk: Rc<RefCell<HardDisk>>,
    footer: [u8; 512],
    pos: usize,
}

impl VhdFile {
    fn new(disk: Rc<RefCell<HardDisk>>) -> VhdFile {
        let mut footer = [0; 512];
        {
            // the first partition reaches to the end of the disk
            let data = &disk.borrow().data;
            let entry = &data[446..462];
            let (heads, sectors) = (entry[5] + 1, entry[6] & 63);
            let cylinders = (data.len() / 512 / heads as usize / sectors as usize) as u16;
            footer[0..8].copy_from_slice(b"conectix");
            footer[8..16].copy_from_slice(&[0, 0, 0, 2, 0, 1, 0, 0]); // features, version
            footer[16..24].fill(0xFF);
            footer[56..58].copy_from_slice(&cylinders.to_be_bytes());
            footer[58] = heads;
            footer[59] = sectors;
            footer[63] = 2; // fixed size
        }
        let sum = !footer.iter().map(|b| *b as u32).sum::<u32>();
        footer[64..68].copy_from_slice(&sum.to_be_bytes());
        VhdFile { disk, footer, pos: 0 }
    }
}

impl Read for VhdFile {
    fn read(&mut self, buf: &mut [u8]) -> Result<usize> {
        let disk = self.disk.borrow();
        let size = disk.data.len();
        let from = if self.pos < size {
            &disk.data[self.pos..]
        } else {
            &self.footer[(self.pos - size).min(512)..]
        };
        let n = buf.len().min(from.len());
        buf[..n].copy_from_slice(&from[..n]);
        self.pos += n;
        Ok(n)
    }
}

impl Write for VhdFile {
    fn write(&mut self, buf: &[u8]) -> Result<usize> {
        let mut disk = self.disk.borrow_mut();
        let end = self.pos + buf.len();
        if end > disk.data.len() {
            return Err(Error::from(ErrorKind::UnexpectedEof));
        }
        if disk.data[self.pos..end] != *buf {
            disk.data[self.pos..end].copy_from_slice(buf);
            disk.written.extend((self.pos / 512) as u32..end.div_ceil(512) as u32);
        }
        self.pos = end;
        Ok(buf.len())
    }
    fn flush(&mut self) -> Result<()> {
        Ok(())
    }
}

impl Seek for VhdFile {
    fn seek(&mut self, to: SeekFrom) -> Result<u64> {
        let size = self.disk.borrow().data.len() as i64 + 512;
        let pos = match to {
            SeekFrom::Start(n) => n as i64,
            SeekFrom::End(n) => size + n,
            SeekFrom::Current(n) => self.pos as i64 + n,
        };
        self.pos = usize::try_from(pos).map_err(|_| Error::from(ErrorKind::InvalidInput))?;
        Ok(pos as u64)
    }
}

pub enum Boot {
    /// Image and drive: 360k, 720k, 1.2m or 1.44m
    Floppy(Vec<u8>, String),
    /// Partitioned disk and the XTIDE Universal BIOS
    Hard(Rc<RefCell<HardDisk>>, Vec<u8>),
}

pub fn power_on(bios: Vec<u8>, boot: Boot) -> (Machine, ExecutionControl) {
    let rom = |name: &str, addr, data| MachineRomEntry {
        name: name.into(),
        addr,
        repeat: 1,
        data,
        ..Default::default()
    };
    let mut roms = vec![rom("bios", 0x10_0000 - bios.len() as u32, bios)];
    let mut hdc = None;
    let drive = match &boot {
        Boot::Floppy(_, drive) => drive.as_str(),
        Boot::Hard(_, xub) => {
            roms.push(rom("xtide", 0xC8000, xub.clone()));
            hdc = Some(HardDriveControllerConfig { hdc_type: HardDiskControllerType::XtIde, drive: None });
            "1.44m" // an empty drive; without any, the BIOSes lose track
        }
    };
    let fd_type = match drive {
        "360k" => FloppyDriveType::Floppy360K,
        "720k" => FloppyDriveType::Floppy720K,
        "1.2m" => FloppyDriveType::Floppy12M,
        "1.44m" => FloppyDriveType::Floppy144M,
        _ => panic!("unknown drive type {drive}"),
    };
    let roms = MachineRomManifest { roms, ..Default::default() };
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
        hdc,
        ..Default::default()
    };
    let mut machine = MachineBuilder::new()
        .with_core_config(Box::new(&Config))
        .with_machine_config(&config)
        .with_roms(roms)
        .build()
        .expect("machine");
    machine.change_state(MachineState::On);
    match boot {
        Boot::Floppy(disk, _) => {
            let fdc = machine.fdc().as_mut().expect("floppy controller");
            fdc.load_image_from(0, disk, None, false).expect("usable disk image");
        }
        Boot::Hard(disk, _) => {
            let vhd = VirtualHardDisk::parse(Box::new(VhdFile::new(disk)), false).expect("hard disk");
            let hdc = machine.xtide_mut().as_mut().expect("hard disk controller");
            hdc.set_vhd(0, vhd).expect("a hard disk geometry that MartyPC knows");
        }
    }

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
