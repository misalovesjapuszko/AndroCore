//! Host battery exposed through the Linux power_supply ABI Android healthd reads.
use crate::errno::ENOENT;
use crate::procfs::{SynthDir, TextFile};
use crate::task::Ctx;
use crate::vfs::{Result, SynthEntry, SyntheticFs};
use parking_lot::Mutex;
use std::sync::Arc;

/// State values match the public iOS battery bridge: unknown, unplugged, charging, full.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Snapshot {
    pub level: Option<u8>,
    pub state: u8,
}
impl Snapshot {
    pub const UNKNOWN: Self = Self {
        level: None,
        state: 0,
    };
    pub fn from_host(level: i32, state: i32) -> Option<Self> {
        if !(-1..=100).contains(&level) || !(0..=3).contains(&state) {
            return None;
        }
        Some(Self {
            level: (level >= 0).then_some(level as u8),
            state: state as u8,
        })
    }
    fn plugged(self) -> bool {
        self.state == 2 || self.state == 3
    }
    fn status(self) -> &'static str {
        match self.state {
            1 => "Discharging",
            2 => "Charging",
            3 => "Full",
            _ => "Unknown",
        }
    }
}

pub struct Battery {
    snapshot: Mutex<Snapshot>,
}
impl Default for Battery {
    fn default() -> Self {
        Self {
            snapshot: Mutex::new(Snapshot::UNKNOWN),
        }
    }
}
impl Battery {
    pub fn update(&self, value: Snapshot) {
        *self.snapshot.lock() = value;
    }
    fn value(&self, path: &str) -> Option<String> {
        let s = *self.snapshot.lock();
        let value = match path {
            "battery/type" => "Battery".into(),
            "battery/status" => s.status().into(),
            "battery/present" => u8::from(s.level.is_some()).to_string(),
            "battery/capacity" => s.level.unwrap_or(0).to_string(),
            "battery/health" => if s.level.is_some() { "Good" } else { "Unknown" }.into(),
            "battery/technology" => "Li-ion".into(),
            // UIKit exposes level and charging state, not these measurements.
            "battery/voltage_now"
            | "battery/current_now"
            | "battery/temp"
            | "battery/charge_counter"
            | "battery/charge_full"
            | "battery/cycle_count" => "0".into(),
            "ac/type" => "Mains".into(),
            "ac/online" => u8::from(s.plugged()).to_string(),
            _ => return None,
        };
        Some(value + "\n")
    }
}

pub struct BatteryFs(pub Arc<Battery>);
impl SyntheticFs for BatteryFs {
    fn lookup(&self, _ctx: &Ctx, rel: &str) -> Result<SynthEntry> {
        let names: &[(&str, u8)] = match rel.trim_matches('/') {
            "" => &[("battery", 4), ("ac", 4)],
            "battery" => &[
                ("type", 8),
                ("status", 8),
                ("present", 8),
                ("capacity", 8),
                ("health", 8),
                ("technology", 8),
                ("voltage_now", 8),
                ("current_now", 8),
                ("temp", 8),
                ("charge_counter", 8),
                ("charge_full", 8),
                ("cycle_count", 8),
            ],
            "ac" => &[("type", 8), ("online", 8)],
            path => {
                return self
                    .0
                    .value(path)
                    .map(|s| SynthEntry::Node(TextFile::new(s)))
                    .ok_or(ENOENT)
            }
        };
        Ok(SynthEntry::Node(SynthDir::new(
            names
                .iter()
                .map(|(name, kind)| (name.to_string(), *kind))
                .collect(),
        )))
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn host_battery_updates_match_healthd_sysfs_contract() {
        let battery = Battery::default();
        assert_eq!(battery.value("battery/present").as_deref(), Some("0\n"));
        for (level, state, status, online) in [
            (72, 1, "Discharging\n", "0\n"),
            (73, 2, "Charging\n", "1\n"),
            (100, 3, "Full\n", "1\n"),
        ] {
            battery.update(Snapshot::from_host(level, state).unwrap());
            assert_eq!(
                battery.value("battery/capacity").unwrap(),
                format!("{level}\n")
            );
            assert_eq!(battery.value("battery/present").as_deref(), Some("1\n"));
            assert_eq!(battery.value("battery/status").as_deref(), Some(status));
            assert_eq!(battery.value("ac/online").as_deref(), Some(online));
        }
        for (level, state) in [(-2, 1), (101, 2), (50, -1), (50, 4)] {
            assert!(Snapshot::from_host(level, state).is_none());
        }
        battery.update(Snapshot::from_host(-1, 0).unwrap());
        assert_eq!(
            battery.value("battery/status").as_deref(),
            Some("Unknown\n")
        );
        assert!(battery.value("battery/nonexistent").is_none());
    }
}
