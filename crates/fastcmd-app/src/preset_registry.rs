use parking_lot::RwLock;
use serde::{Deserialize, Serialize};
use std::collections::BTreeMap;

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct PresetDescriptor {
    pub tool_id: String,
    pub command: String,
    pub component_key: String,
    pub keep_alive: bool,
    pub tray_accessible: bool,
    pub supports_video_drop: bool,
}
pub struct PresetRegistry {
    descriptors: RwLock<BTreeMap<String, PresetDescriptor>>,
}
impl Default for PresetRegistry {
    fn default() -> Self {
        let registry = Self {
            descriptors: RwLock::default(),
        };
        for (id, command, component, keep_alive, video) in [
            (
                "preset.video_preview",
                "video_preview",
                "VideoPreview",
                true,
                true,
            ),
            (
                "preset.android.recording",
                "recording",
                "AndroidRecording",
                true,
                false,
            ),
            (
                "preset.android.scrcpy",
                "scrcpy",
                "AndroidScrcpy",
                true,
                false,
            ),
            ("preset.colors", "colors", "Colors", false, false),
        ] {
            registry.register(PresetDescriptor {
                tool_id: id.into(),
                command: command.into(),
                component_key: component.into(),
                keep_alive,
                tray_accessible: true,
                supports_video_drop: video,
            });
        }
        registry
    }
}
impl PresetRegistry {
    pub fn register(&self, descriptor: PresetDescriptor) {
        self.descriptors
            .write()
            .insert(descriptor.tool_id.clone(), descriptor);
    }
    pub fn get(&self, tool_id: &str) -> Option<PresetDescriptor> {
        self.descriptors.read().get(tool_id).cloned()
    }
    pub fn all(&self) -> Vec<PresetDescriptor> {
        self.descriptors.read().values().cloned().collect()
    }
    pub fn tray_presets(&self) -> Vec<PresetDescriptor> {
        self.all()
            .into_iter()
            .filter(|d| d.tray_accessible)
            .collect()
    }
}
