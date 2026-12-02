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
    /// Show the GPU temperature (defaults to true)
    pub show_temperature: Option<bool>,
    /// Select when the current percentage is over this value [[1-100]]
    pub auto_select_over: Option<u8>,
}

pub struct Gpu {
    pub enable: bool,
    usage: Arc<AtomicU8>,
    temperature: Arc<AtomicU8>,
    show_temperature: bool,
    auto_select_over: Option<u8>,
}

impl From<GpuConfig> for Gpu {
    fn from(value: GpuConfig) -> Self {
        let usage = Arc::new(AtomicU8::new(0));
        let temperature = Arc::new(AtomicU8::new(0));
        let interval = Duration::from_secs(value.data_refresh_interval.unwrap_or(2).max(1));
        if value.enable {
            let (usage, temperature) = (usage.clone(), temperature.clone());
            // shortcut: NVIDIA only (nvidia-smi on PATH); other vendors would need the Windows "GPU Engine" perf counters.
            std::thread::spawn(move || {
                loop {
                    if let Ok(out) = Command::new("nvidia-smi")
                        .args([
                            "--query-gpu=utilization.gpu,temperature.gpu",
                            "--format=csv,noheader,nounits",
                        ])
                        .creation_flags(0x0800_0000) // CREATE_NO_WINDOW
                        .output()
                    {
                        let text = String::from_utf8_lossy(&out.stdout);
                        let mut parts = text.trim().split(',').map(|p| p.trim().parse::<u8>());
                        if let (Some(Ok(u)), Some(Ok(t))) = (parts.next(), parts.next()) {
                            usage.store(u, Ordering::Relaxed);
                            temperature.store(t, Ordering::Relaxed);
                        }
                    }
                    std::thread::sleep(interval);
                }
            });
        }
        Self {
            enable: value.enable,
            usage,
            temperature,
            show_temperature: value.show_temperature.unwrap_or(true),
            auto_select_over: value.auto_select_over.map(|o| o.clamp(1, 100)),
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

        let used = self.usage.load(Ordering::Relaxed);
        let selected = self.auto_select_over.is_some_and(|o| used >= o);
        let auto_text_color = config.auto_select_text.filter(|_| selected);
        let temp = if self.show_temperature {
            format!(" {}°C", self.temperature.load(Ordering::Relaxed))
        } else {
            String::new()
        };

        let mut layout_job = LayoutJob::simple(
            egui_phosphor::regular::GRAPHICS_CARD.to_string(),
            config.icon_font_id.clone(),
            auto_text_color.unwrap_or(ctx.style().visuals.selection.stroke.color),
            100.0,
        );
        layout_job.append(
            &format!("GPU: {used}%{temp}"),
            10.0,
            TextFormat {
                font_id: config.text_font_id.clone(),
                color: auto_text_color.unwrap_or(ctx.style().visuals.text_color()),
                valign: Align::Center,
                ..Default::default()
            },
        );

        let auto_focus_fill = config.auto_select_fill;
        config.apply_on_widget(false, ui, |ui| {
            SelectableFrame::new_auto(selected, auto_focus_fill)
                .show(ui, |ui| ui.add(Label::new(layout_job).selectable(false)));
        });
    }
}
