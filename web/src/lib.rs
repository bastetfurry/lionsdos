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

#[wasm_bindgen]
pub struct Xt {
    pub width: usize,
    pub height: usize,
    machine: Machine,
    exec: ExecutionControl,
    disk: Rc<RefCell<pc::HardDisk>>,
    dos: bool,
}

#[wasm_bindgen]
impl Xt {
    #[wasm_bindgen(constructor)]
    pub fn new(bios: Vec<u8>, xub: Vec<u8>, disk: Vec<u8>, vga: Option<Vec<u8>>, turbo: bool) -> Xt {
        let disk = Rc::new(RefCell::new(pc::HardDisk { data: disk, written: Default::default() }));
        let cards = pc::Cards { vga, adlib: true, mouse: true, turbo, ram: None, ems: None };
        let (machine, exec) = pc::power_on(bios, pc::Boot::Hard(disk.clone(), xub), cards);
        Xt { width: 0, height: 0, machine, exec, disk, dos: false }
    }

    /// Is the BIOS still at work? DOS has begun when INT 21h points into RAM,
    /// while INT 10h still points to a ROM; in the BIOS's memory test it does
    /// not. Looked for until it happens once, as drivers take over INT 10h.
    pub fn booting(&self) -> bool {
        !self.dos
    }

    /// Numbers of the sectors written since the last call
    pub fn written(&mut self) -> Vec<u32> {
        std::mem::take(&mut self.disk.borrow_mut().written).into_iter().collect()
    }

    pub fn sector(&self, number: usize) -> Vec<u8> {
        self.disk.borrow().data[number * 512..][..512].to_vec()
    }

    pub fn run(&mut self, ms: u32) {
        if self.dos {
            return pc::run(&mut self.machine, &mut self.exec, ms);
        }
        for _ in 0..ms {
            pc::run(&mut self.machine, &mut self.exec, 1);
            let segment = |int: usize| self.peek(int * 4 + 2) as u16 | (self.peek(int * 4 + 3) as u16) << 8;
            self.dos |= segment(0x10) >= 0xC000 && (1..0xA000).contains(&segment(0x21));
        }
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

    /// Take the last complete picture; its size is in width and height then
    pub fn frame(&mut self) -> Vec<u8> {
        let (w, h, rgba) = pc::picture(&mut self.machine);
        self.width = w;
        self.height = h;
        rgba
    }

    /// The mouse has moved by so many steps; which buttons are down?
    pub fn mouse(&mut self, x: i8, y: i8, left: bool, right: bool) {
        if let Some(mouse) = self.machine.mouse_mut() {
            mouse.update(left, right, x as f32, y as f32);
        }
    }

    /// Sample rate of the speaker (mono); the AdLib (stereo) has ADLIB_RATE
    pub fn speaker_rate(&self) -> u32 {
        self.machine.get_sound_sources()[0].sample_rate
    }

    pub fn adlib_rate(&self) -> u32 {
        pc::ADLIB_RATE
    }

    /// Samples (0 to 1) since the last call
    pub fn speaker(&mut self) -> Vec<f32> {
        self.machine.get_sound_sources()[0].receiver.try_iter().collect()
    }

    /// Samples (-1 to 1) since the last call, left and right in turn
    pub fn adlib(&mut self) -> Vec<f32> {
        self.machine.get_sound_sources()[1].receiver.try_iter().collect()
    }

    pub fn peek(&self, addr: usize) -> u8 {
        self.machine.bus().peek_u8(addr).unwrap_or(0xFF)
    }
}
