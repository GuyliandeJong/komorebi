//! CPU package temperature from HWiNFO's shared memory.
//! Needs HWiNFO running with "Shared Memory Support" ticked in its Settings.
use windows::Win32::Foundation::CloseHandle;
use windows::Win32::System::Memory::FILE_MAP_READ;
use windows::Win32::System::Memory::MapViewOfFile;
use windows::Win32::System::Memory::OpenFileMappingA;
use windows::Win32::System::Memory::UnmapViewOfFile;
use windows::core::s;

// Layout of HWiNFO_SENSORS_SHARED_MEM2 (packed): header is 44 bytes; a reading is
// type u32, sensor idx u32, id u32, label 128, user label 128, unit 16, then f64 value.
const OFF_READINGS: usize = 32;
const SZ_READING: usize = 36;
const NUM_READINGS: usize = 40;
const VALUE_OFFSET: usize = 284;

fn u32_at(p: *const u8, o: usize) -> u32 {
    unsafe { (p.add(o) as *const u32).read_unaligned() }
}

fn label_at(p: *const u8, o: usize) -> String {
    let bytes = unsafe { std::slice::from_raw_parts(p.add(o), 128) };
    let end = bytes.iter().position(|b| *b == 0).unwrap_or(128);
    String::from_utf8_lossy(&bytes[..end]).into_owned()
}

/// Returns the CPU package/die temperature in °C, or None if HWiNFO sharing is off.
pub fn cpu_temperature() -> Option<f64> {
    unsafe {
        let handle = OpenFileMappingA(FILE_MAP_READ.0, false, s!(r"Global\HWiNFO_SENS_SM2")).ok()?;
        let view = MapViewOfFile(handle, FILE_MAP_READ, 0, 0, 0);
        let base = view.Value as *const u8;
        let mut result = None;
        // 'SiWH' signature, 0xDEAD once HWiNFO has stopped sharing
        if !base.is_null() && u32_at(base, 0) == 0x5369_5748 {
            let off = u32_at(base, OFF_READINGS) as usize;
            let size = u32_at(base, SZ_READING) as usize;
            let n = u32_at(base, NUM_READINGS) as usize;
            for i in 0..n {
                let r = base.add(off + i * size);
                if u32_at(r, 0) != 1 {
                    continue; // 1 = temperature
                }
                let label = label_at(r, 12);
                // shortcut: first matching label wins ("CPU Package" Intel, "Tctl/Tdie" AMD); hybrid/multi-CPU boards may need a pick.
                if label.starts_with("CPU Package") || label.contains("Tctl/Tdie") {
                    result = Some((r.add(VALUE_OFFSET) as *const f64).read_unaligned());
                    break;
                }
            }
        }
        if !base.is_null() {
            let _ = UnmapViewOfFile(windows::Win32::System::Memory::MEMORY_MAPPED_VIEW_ADDRESS { Value: view.Value });
        }
        let _ = CloseHandle(handle);
        result
    }
}
