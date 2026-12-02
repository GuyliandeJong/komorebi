use crate::render::RenderConfig;
use crate::selected_frame::SelectableFrame;
use crate::widgets::widget::BarWidget;
use eframe::egui::Align;
use eframe::egui::Context;
use eframe::egui::Label;
use eframe::egui::TextFormat;
use eframe::egui::Ui;
use eframe::egui::text::LayoutJob;
use serde::Deserialize;
use serde::Serialize;
use std::os::windows::process::CommandExt;
use std::process::Command;
use std::sync::Arc;
use std::sync::atomic::AtomicU8;
use std::sync::atomic::Ordering;
use std::time::Duration;

#[derive(Copy, Clone, Debug, Serialize, Deserialize)]
#[cfg_attr(feature = "schemars", derive(schemars::JsonSchema))]
/// GPU widget configuration (NVIDIA only: polls nvidia-smi)
pub struct GpuConfig {
    /// Enable the Gpu widget
    pub enable: bool,
    /// Data refresh interval in seconds
    #[cfg_attr(feature = "schemars", schemars(extend("default" = 2)))]
    pub data_refresh_interval: Option<u64>,
}

pub struct Gpu {
    pub enable: bool,
    usage: Arc<AtomicU8>,
}

impl From<GpuConfig> for Gpu {
    fn from(value: GpuConfig) -> Self {
        let usage = Arc::new(AtomicU8::new(0));
        let interval = Duration::from_secs(value.data_refresh_interval.unwrap_or(2).max(1));
        if value.enable {
            let usage = usage.clone();
            // shortcut: NVIDIA only (nvidia-smi on PATH); other vendors would need the Windows "GPU Engine" perf counters.
            std::thread::spawn(move || {
                loop {
                    if let Ok(out) = Command::new("nvidia-smi")
                        .args([
                            "--query-gpu=utilization.gpu",
                            "--format=csv,noheader,nounits",
                        ])
                        .creation_flags(0x0800_0000) // CREATE_NO_WINDOW
                        .output()
                        && let Ok(v) = String::from_utf8_lossy(&out.stdout).trim().parse::<u8>()
                    {
                        usage.store(v, Ordering::Relaxed);
                    }
                    std::thread::sleep(interval);
                }
            });
        }
        Self {
            enable: value.enable,
            usage,
        }
    }
}

impl BarWidget for Gpu {
    fn render(&mut self, ctx: &Context, ui: &mut Ui, config: &mut RenderConfig) {
        if !self.enable {
            return;
        }
        // keep repainting so the value updates while the bar is otherwise idle
        ctx.request_repaint_after(Duration::from_secs(2));

        let mut layout_job = LayoutJob::simple(
            egui_phosphor::regular::GRAPHICS_CARD.to_string(),
            config.icon_font_id.clone(),
            ctx.style().visuals.selection.stroke.color,
            100.0,
        );
        layout_job.append(
            &format!("GPU: {}%", self.usage.load(Ordering::Relaxed)),
            10.0,
            TextFormat {
                font_id: config.text_font_id.clone(),
                color: ctx.style().visuals.text_color(),
                valign: Align::Center,
                ..Default::default()
            },
        );

        config.apply_on_widget(false, ui, |ui| {
            SelectableFrame::new(false)
                .show(ui, |ui| ui.add(Label::new(layout_job).selectable(false)));
        });
    }
}
