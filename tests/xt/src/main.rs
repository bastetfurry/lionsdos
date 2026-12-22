// SPDX-License-Identifier: GPL-3.0-only
//! Headless XT for the test suite: an IBM 5160 with a cycle-accurate 4.77 MHz
//! 8088, 640 KB, CGA and one floppy drive, running MartyPC's core.
//!
//!     xt BIOS.ROM DISK.IMG 360k|720k|1.2m|1.44m|XTIDE.ROM [VGA.ROM]
//!
//! With a VGA BIOS the PC has a VGA, an AdLib and a mouse instead of a CGA.
//! XT_RAM=D0000-EFFFF in the environment: a memory card there, upper memory.
//! XT_EMS=260,E000 in the environment: a Lo-tech 2 MB EMS board, port and page frame.
//!
//! Commands on stdin, one per line; each is answered on stdout:
//!     run MS          run for MS milliseconds of emulated time -> "ok"
//!     key CODE...     press and release keys together          -> "ok"
//!     mouse X Y LR    move it and press (1) or release (0) left and right button
//!     shot FILE       picture as PPM
//!     peek ADDR LEN   read memory, hexadecimal arguments       -> hex bytes
//!     disk FILE [ro]  another diskette into the drive, write-protected with
//!                     ro. Read from FILE once, never written: one taken out
//!                     and put in again comes back as it was left.
//!     eject           none
//!     save FILE       the diskette in the drive, as it is now, to FILE as a raw image
mod pc;

use std::{
    cell::RefCell,
    env, fs,
    collections::HashMap,
    io::{self, BufRead, Write},
    rc::Rc,
};

use marty_core::{devices::keyboard::KeyboardModifiers, keys::MartyKey};
use pc::{picture, run, Boot, Cards, HardDisk};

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
        "f2" => F2,
        "f3" => F3,
        "f6" => F6,
        "f9" => F9,
        "f10" => F10,
        "up" => ArrowUp,
        "down" => ArrowDown,
        "left" => ArrowLeft,
        "right" => ArrowRight,
        "home" => Home,
        "end" => End,
        "pgup" => PageUp,
        "pgdn" => PageDown,
        "delete" => Delete,
        "insert" => Insert,
        "semicolon" => Semicolon,
        _ => match name.as_bytes() {
            [c @ b'a'..=b'z'] => LETTERS[(c - b'a') as usize],
            [c @ b'0'..=b'9'] => DIGITS[(c - b'0') as usize],
            _ => return Option::None,
        },
    })
}

fn main() {
    let args: Vec<String> = env::args().collect();
    let [_, bios, image, drive, vga @ ..] = &args[..] else {
        eprintln!("usage: xt BIOS.ROM DISK.IMG 360k|720k|1.2m|1.44m|XTIDE.ROM [VGA.ROM]");
        std::process::exit(2);
    };
    // the image is copied into memory, the file is never written
    let disk = fs::read(image).expect("disk image");
    let boot = match fs::read(drive) {
        Ok(xub) => {
            let disk = HardDisk { data: disk, written: Default::default() };
            Boot::Hard(Rc::new(RefCell::new(disk)), xub)
        }
        Err(_) => Boot::Floppy(disk, drive.clone()),
    };
    let (mut machine, mut exec) = pc::power_on(
        fs::read(bios).expect("BIOS image"),
        boot,
        Cards {
            vga: vga.first().map(|f| fs::read(f).expect("VGA BIOS image")),
            adlib: !vga.is_empty(),
            mouse: !vga.is_empty(),
            turbo: false,
            ram: env::var("XT_RAM").ok().map(|r| {
                let (from, to) = r.split_once('-').expect("XT_RAM=FROM-TO");
                let hex = |h| u32::from_str_radix(h, 16).expect("XT_RAM in hexadecimal");
                (hex(from), hex(to) + 1 - hex(from))
            }),
            ems: env::var("XT_EMS").ok().map(|e| {
                let (port, frame) = e.split_once(',').expect("XT_EMS=PORT,SEGMENT");
                (u16::from_str_radix(port, 16).expect("XT_EMS in hexadecimal"),
                 u32::from_str_radix(frame, 16).expect("XT_EMS in hexadecimal"))
            }),
        },
    );
    let mut shelf = HashMap::new(); // diskettes taken out, by name
    let mut inside: Option<String> = None;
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
            // a key down or up and no time passing, to measure what follows
            ["press", name] => {
                machine.key_press(key(name).unwrap_or_else(|| panic!("unknown key {name}")),
                                  KeyboardModifiers::default());
                println!("ok");
            }
            ["release", name] => {
                machine.key_release(key(name).unwrap_or_else(|| panic!("unknown key {name}")));
                println!("ok");
            }
            ["mouse", x, y, buttons] => {
                let mouse = machine.mouse_mut().as_mut().expect("mouse");
                mouse.update(&buttons[..1] == "1", &buttons[1..] == "1", x.parse().expect("x"), y.parse().expect("y"));
                println!("ok");
            }
            ["shot", file] => {
                let (w, h, rgba) = picture(&mut machine);
                let mut out = format!("P6 {w} {h} 255\n").into_bytes();
                out.extend(rgba.chunks_exact(4).flat_map(|p| [p[0], p[1], p[2]]));
                fs::write(file, out).expect("picture");
                println!("ok");
            }
            ["disk", file, ref ro @ ..] => {
                let fdc = machine.fdc().as_mut().expect("floppy controller");
                if let (Some(name), (Some(image), _)) = (inside.take(), fdc.get_image(0)) {
                    shelf.insert(name, image);
                }
                fdc.unload_image(0);
                match shelf.get(file) {
                    Some(image) => fdc.attach_image(0, image.read().unwrap().clone(), None, false),
                    None => fdc.load_image_from(0, fs::read(file).expect("disk image"), None, false),
                }
                .expect("usable disk image");
                fdc.write_protect(0, ro == ["ro"]);
                inside = Some(file.to_string());
                println!("ok");
            }
            ["eject"] => {
                let fdc = machine.fdc().as_mut().expect("floppy controller");
                if let (Some(name), (Some(image), _)) = (inside.take(), fdc.get_image(0)) {
                    shelf.insert(name, image);
                }
                fdc.unload_image(0);
                println!("ok");
            }
            ["save", file] => {
                let fdc = machine.fdc().as_mut().expect("floppy controller");
                let image = fdc.get_image(0).0.expect("a diskette in the drive");
                let mut image = image.write().unwrap();
                fluxfox::ImageWriter::<fs::File>::new(&mut image)
                    .with_format(fluxfox::DiskImageFileFormat::RawSectorImage)
                    .with_path(file.into())
                    .write()
                    .expect("diskette written");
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
