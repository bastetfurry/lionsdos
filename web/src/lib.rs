// SPDX-License-Identifier: GPL-3.0-only
//! The XT for a web page. player.html drives it: run() for the time that has
//! passed, then show frame() and play audio().
#[path = "../../tests/xt/src/pc.rs"]
mod pc;

use std::{cell::RefCell, rc::Rc};

use marty_core::{
    devices::keyboard::KeyboardModifiers,
    keys::MartyKey,
    machine::{ExecutionControl, Machine},
};
use wasm_bindgen::prelude::*;

/// Picture with some of the border around the 640x200 pixels
const APERTURE: usize = 1;
#[rustfmt::skip]
const PALETTE: [[u8; 3]; 16] = [
    [0x00, 0x00, 0x00], [0x00, 0x00, 0xAA], [0x00, 0xAA, 0x00], [0x00, 0xAA, 0xAA],
    [0xAA, 0x00, 0x00], [0xAA, 0x00, 0xAA], [0xAA, 0x55, 0x00], [0xAA, 0xAA, 0xAA],
    [0x55, 0x55, 0x55], [0x55, 0x55, 0xFF], [0x55, 0xFF, 0x55], [0x55, 0xFF, 0xFF],
    [0xFF, 0x55, 0x55], [0xFF, 0x55, 0xFF], [0xFF, 0xFF, 0x55], [0xFF, 0xFF, 0xFF],
];

#[wasm_bindgen]
pub struct Xt {
    machine: Machine,
    exec: ExecutionControl,
    disk: Rc<RefCell<pc::HardDisk>>,
}

#[wasm_bindgen]
impl Xt {
    #[wasm_bindgen(constructor)]
    pub fn new(bios: Vec<u8>, xub: Vec<u8>, disk: Vec<u8>) -> Xt {
        let disk = Rc::new(RefCell::new(pc::HardDisk { data: disk, written: Default::default() }));
        let (machine, exec) = pc::power_on(bios, pc::Boot::Hard(disk.clone(), xub));
        Xt { machine, exec, disk }
    }

    /// Is the BIOS still at work? DOS has begun when INT 21h points into RAM.
    /// INT 10h points to a ROM then; in the BIOS's memory test it does not.
    pub fn booting(&self) -> bool {
        let segment = |int: usize| self.peek(int * 4 + 2) as u16 | (self.peek(int * 4 + 3) as u16) << 8;
        segment(0x10) < 0xC000 || segment(0x21) == 0 || segment(0x21) >= 0xA000
    }

    /// Numbers of the sectors written since the last call
    pub fn written(&mut self) -> Vec<u32> {
        std::mem::take(&mut self.disk.borrow_mut().written).into_iter().collect()
    }

    pub fn sector(&self, number: usize) -> Vec<u8> {
        self.disk.borrow().data[number * 512..][..512].to_vec()
    }

    pub fn run(&mut self, ms: u32) {
        pc::run(&mut self.machine, &mut self.exec, ms);
    }

    /// `code` is a KeyboardEvent.code; false if the XT has no such key.
    pub fn key(&mut self, code: &str, down: bool) -> bool {
        let Ok(key) = code.parse::<MartyKey>() else { return false };
        if down {
            self.machine.key_press(key, KeyboardModifiers::default());
        } else {
            self.machine.key_release(key);
        }
        true
    }

    pub fn width(&mut self) -> u32 {
        self.machine.primary_videocard().unwrap().get_display_apertures()[APERTURE].w
    }

    pub fn height(&mut self) -> u32 {
        self.machine.primary_videocard().unwrap().get_display_apertures()[APERTURE].h
    }

    /// The last complete picture as RGBA, width() x height()
    pub fn frame(&mut self) -> Vec<u8> {
        let card = self.machine.primary_videocard().unwrap();
        let extents = card.get_display_extents();
        let a = &extents.apertures[APERTURE];
        let (x, y, w, h) = (a.x as usize, a.y as usize, a.w as usize, a.h as usize);
        let buf = card.get_display_buf();
        let mut out = Vec::with_capacity(w * h * 4);
        for row in buf.chunks_exact(extents.row_stride).skip(y).take(h) {
            for pixel in &row[x..x + w] {
                let [r, g, b] = PALETTE[(pixel & 15) as usize];
                out.extend_from_slice(&[r, g, b, 255]);
            }
        }
        out
    }

    pub fn audio_rate(&self) -> u32 {
        self.machine.get_sound_sources()[0].sample_rate
    }

    /// Speaker samples (0 to 1) since the last call
    pub fn audio(&mut self) -> Vec<f32> {
        self.machine.get_sound_sources()[0].receiver.try_iter().collect()
    }

    pub fn peek(&self, addr: usize) -> u8 {
        self.machine.bus().peek_u8(addr).unwrap_or(0xFF)
    }
}
