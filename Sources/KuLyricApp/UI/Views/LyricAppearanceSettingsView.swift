import KuLyricCore
import SwiftUI

public struct LyricAppearanceSettingsView: View {
    @ObservedObject public var coordinator: LyricCoordinator
    @State private var showPrimaryFontPicker = false
    @State private var showSecondaryFontPicker = false

    public init(coordinator: LyricCoordinator) {
        self.coordinator = coordinator
    }

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                HStack {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("歌词外观与特效")
                            .font(.system(size: 24, weight: .bold))
                        Text("所有参数实时生效，支持逐字卡拉OK、霓虹发光、渐变流光、描边与毛玻璃")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button {
                        coordinator.togglePreviewDemo()
                    } label: {
                        Label(
                            coordinator.isPreviewDemoActive ? "停止桌面演示" : "在桌面实时演示",
                            systemImage: coordinator.isPreviewDemoActive ? "stop.circle.fill" : "sparkles"
                        )
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(coordinator.isPreviewDemoActive ? .orange : .accentColor)
                }

                // Inline live preview stage
                inlinePreviewStage

                // Built-in theme presets
                presetsSection

                // Typography
                settingsCard(title: "字体与间距", icon: "textformat") {
                    HStack {
                        Text("主歌词字体")
                        Spacer()
                        Button(coordinator.config.fontName) { showPrimaryFontPicker = true }
                            .buttonStyle(.bordered)
                    }

                    sliderRow(title: "主歌词字号", value: $coordinator.config.fontSize, range: 16...72, unit: "pt")

                    Picker("主歌词字重", selection: $coordinator.config.fontWeight) {
                        ForEach(LyricFontWeightOption.allCases) { w in
                            Text(w.label).tag(w)
                        }
                    }

                    Divider()

                    HStack {
                        Text("副行 / 译文字体")
                        Spacer()
                        Button(coordinator.config.secondaryFontName) { showSecondaryFontPicker = true }
                            .buttonStyle(.bordered)
                    }

                    sliderRow(title: "副行 / 译文字号", value: $coordinator.config.secondaryFontSize, range: 11...36, unit: "pt")
                    sliderRow(title: "横向字间距", value: $coordinator.config.letterSpacing, range: 0...10, step: 0.5, unit: "pt")
                    sliderRow(title: "横向行间距", value: $coordinator.config.lineSpacing, range: 0...28, unit: "pt")
                }

                // Colors & Karaoke
                settingsCard(title: "色彩与逐字卡拉OK", icon: "paintpalette") {
                    Toggle("逐字卡拉 OK 进度扫色（KRC 逐字高亮）", isOn: $coordinator.config.karaokeEnabled)
                    Toggle("已唱文字启用双色渐变", isOn: $coordinator.config.useGradientFill)
                    Toggle("赛博彩虹流动动画", isOn: $coordinator.config.rainbowFlowEnabled)

                    Divider()

                    HStack(spacing: 18) {
                        colorSwatchPicker("已唱主色", hex: $coordinator.config.playedColorHex)
                        if coordinator.config.useGradientFill {
                            colorSwatchPicker("渐变尾色", hex: $coordinator.config.playedGradientEndHex)
                        }
                        colorSwatchPicker("未唱底色", hex: $coordinator.config.unplayedColorHex)
                        colorSwatchPicker("副行/译文", hex: $coordinator.config.secondaryColorHex)
                    }

                    sliderRow(title: "未唱文字不透明度", value: $coordinator.config.unplayedOpacity, range: 0.2...1.0, step: 0.02, format: "%.0f%%", multiplier: 100)
                    sliderRow(title: "副行文字不透明度", value: $coordinator.config.secondaryOpacity, range: 0.2...1.0, step: 0.02, format: "%.0f%%", multiplier: 100)
                }

                // Glow, Stroke, Shadow
                settingsCard(title: "光效、描边与阴影", icon: "wand.and.stars") {
                    Toggle("霓虹辉光效果", isOn: $coordinator.config.glowEnabled)
                    if coordinator.config.glowEnabled {
                        HStack {
                            colorSwatchPicker("辉光颜色", hex: $coordinator.config.glowColorHex)
                            Spacer()
                        }
                        sliderRow(title: "辉光扩散半径", value: $coordinator.config.glowRadius, range: 2...24, unit: "pt")
                    }

                    Divider()

                    Toggle("文字锐利描边", isOn: $coordinator.config.strokeEnabled)
                    if coordinator.config.strokeEnabled {
                        HStack {
                            colorSwatchPicker("描边颜色", hex: $coordinator.config.strokeColorHex)
                            Spacer()
                        }
                        sliderRow(title: "描边宽度", value: $coordinator.config.strokeWidth, range: 0.4...3.5, step: 0.1, format: "%.1f", unit: "pt")
                    }

                    Divider()

                    Toggle("柔和文字投影", isOn: $coordinator.config.shadowEnabled)
                    if coordinator.config.shadowEnabled {
                        sliderRow(title: "投影模糊半径", value: $coordinator.config.shadowRadius, range: 1...18, unit: "pt")
                        sliderRow(title: "投影不透明度", value: $coordinator.config.shadowOpacity, range: 0.1...1.0, step: 0.05, format: "%.0f%%", multiplier: 100)
                    }
                }

                // Backdrop & Animation
                settingsCard(title: "背板玻璃、透明与换句动效", icon: "rectangle.on.rectangle.angled") {
                    Picker("背板材质", selection: $coordinator.config.backdropStyle) {
                        ForEach(BackdropStyle.allCases) { b in
                            Text(b.label).tag(b)
                        }
                    }

                    if coordinator.config.backdropStyle != .none {
                        HStack {
                            colorSwatchPicker("背板色调", hex: $coordinator.config.backdropColorHex)
                            Spacer()
                        }
                        sliderRow(title: "背板浓度", value: $coordinator.config.backdropOpacity, range: 0.1...0.95, step: 0.02, format: "%.0f%%", multiplier: 100)
                        sliderRow(title: "背板圆角", value: $coordinator.config.backdropCornerRadius, range: 0...32, unit: "pt")
                        sliderRow(title: "水平内边距", value: $coordinator.config.backdropPaddingH, range: 8...54, unit: "pt")
                        sliderRow(title: "垂直内边距", value: $coordinator.config.backdropPaddingV, range: 4...32, unit: "pt")
                    }

                    Divider()

                    sliderRow(title: "整体窗口不透明度", value: $coordinator.config.overallOpacity, range: 0.25...1.0, step: 0.02, format: "%.0f%%", multiplier: 100)

                    Picker("换句过渡动效", selection: $coordinator.config.transitionStyle) {
                        ForEach(LineTransitionStyle.allCases) { tr in
                            Text(tr.label).tag(tr)
                        }
                    }
                }
            }
            .padding(24)
        }
        .sheet(isPresented: $showPrimaryFontPicker) {
            FontPickerSheet(selectedFontName: $coordinator.config.fontName)
        }
        .sheet(isPresented: $showSecondaryFontPicker) {
            FontPickerSheet(selectedFontName: $coordinator.config.secondaryFontName)
        }
    }

    private var inlinePreviewStage: some View {
        let cfg = coordinator.config
        let font = LyricFontBuilder.swiftUIFont(name: cfg.fontName, size: min(34, cfg.fontSize), weight: cfg.fontWeight)
        let subFont = LyricFontBuilder.swiftUIFont(name: cfg.secondaryFontName, size: min(17, cfg.secondaryFontSize), weight: .medium)

        return ZStack {
            LinearGradient(
                colors: [Color(hex: "#0F172A"), Color(hex: "#1E293B"), Color(hex: "#0C4A6E")],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )

            LyricBackdropContainer(config: cfg, isHoveredUnlocked: false) {
                VStack(spacing: max(4, cfg.lineSpacing * 0.7)) {
                    KaraokeHorizontalLine(
                        text: "河岸灯光次第明 小船穿桥过",
                        progress: 0.62,
                        font: font,
                        config: cfg,
                        isActive: true
                    )
                    if cfg.showTranslation {
                        Text("Lights line the river as a boat slips beneath the bridge")
                            .font(subFont)
                            .foregroundStyle(Color(hex: cfg.secondaryColorHex).opacity(cfg.secondaryOpacity))
                    }
                }
            }
            .padding(16)
        }
        .frame(height: 132)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.8)
        )
    }

    private var presetsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("精选预设主题")
                .font(.headline)

            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
                ForEach(LyricThemePreset.builtIns) { preset in
                    let isSelected = coordinator.config.activePresetId == preset.id
                    Button {
                        coordinator.applyPreset(preset)
                    } label: {
                        VStack(alignment: .leading, spacing: 6) {
                            HStack(spacing: 6) {
                                Circle()
                                    .fill(
                                        LinearGradient(
                                            colors: [Color(hex: preset.playedColorHex), Color(hex: preset.playedGradientEndHex)],
                                            startPoint: .topLeading,
                                            endPoint: .bottomTrailing
                                        )
                                    )
                                    .frame(width: 14, height: 14)
                                Text(preset.name)
                                    .font(.subheadline.weight(.semibold))
                                Spacer()
                                if isSelected {
                                    Image(systemName: "checkmark.circle.fill")
                                        .foregroundStyle(Color.accentColor)
                                        .font(.caption)
                                }
                            }
                            Text(preset.subtitle)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                        .padding(12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .strokeBorder(isSelected ? Color.accentColor : Color.primary.opacity(0.08), lineWidth: isSelected ? 1.5 : 0.8)
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private func settingsCard<Content: View>(title: String, icon: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Label(title, systemImage: icon)
                .font(.headline)
            content()
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.8)
        )
    }

    private func sliderRow(
        title: String,
        value: Binding<Double>,
        range: ClosedRange<Double>,
        step: Double = 1,
        format: String = "%.0f",
        unit: String = "",
        multiplier: Double = 1
    ) -> some View {
        HStack(spacing: 12) {
            Text(title)
                .frame(width: 130, alignment: .leading)
            Slider(value: value, in: range, step: step)
            Text(String(format: format, value.wrappedValue * multiplier) + unit)
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(width: 48, alignment: .trailing)
        }
    }

    private func colorSwatchPicker(_ title: String, hex: Binding<String>) -> some View {
        let binding = Binding<Color>(
            get: { Color(hex: hex.wrappedValue) },
            set: { newColor in
                hex.wrappedValue = newColor.toHexString()
                coordinator.config.activePresetId = nil
            }
        )
        return VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
            ColorPicker("", selection: binding, supportsOpacity: false)
                .labelsHidden()
        }
    }
}
