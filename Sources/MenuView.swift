import SwiftUI

struct MenuView: View {
    @ObservedObject var m: AppModel
    private let warm = LinearGradient(colors: [Color(red: 1, green: 0.62, blue: 0.25), Color(red: 1, green: 0.42, blue: 0.2)],
                                      startPoint: .top, endPoint: .bottom)
    private let time = Date.FormatStyle(date: .omitted, time: .shortened)

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            header
            if !m.hasAccessibility { accessibilityBanner }
            brightness
            warmth
            looks
            sunRow
            Divider()
            toggles
            footer
        }
        .padding(16)
        .frame(width: 310)
        .tint(Color(red: 1, green: 0.55, blue: 0.2))
    }

    private var header: some View {
        HStack(spacing: 12) {
            Image(systemName: m.menuIcon + ".fill")
                .font(.system(size: 22))
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(warm)
                .frame(width: 36, height: 36)
                .background(Circle().fill(Color.orange.opacity(0.14)))
            VStack(alignment: .leading, spacing: 2) {
                Text(m.phaseTitle).font(.headline)
                Text(m.phaseSubtitle).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Text("\(String(Int(m.currentKelvin.rounded())))K")
                .font(.caption.monospacedDigit().weight(.medium))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 8).padding(.vertical, 4)
                .background(Capsule().fill(.quaternary))
        }
    }

    private var accessibilityBanner: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label("Brightness keys need Accessibility access", systemImage: "keyboard")
                .font(.caption.weight(.semibold))
            Text("Turn on Dusk in Privacy & Security → Accessibility. It picks up the change on its own.")
                .font(.caption).foregroundStyle(.secondary)
            Button("Open Settings") { m.openAccessibilitySettings() }.controlSize(.small)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color.orange.opacity(0.12)))
    }

    private var brightness: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(m.monitorName).font(.subheadline.weight(.medium))
                Spacer()
                Text("\(Int((m.brightness * 100).rounded()))%").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            }
            HStack(spacing: 8) {
                Image(systemName: "sun.min").foregroundStyle(.secondary)
                Slider(value: $m.brightness, in: 0...1)
                Image(systemName: "sun.max").foregroundStyle(.secondary)
            }
            if !m.hardwareBrightness {
                Text("No DDC on this connection — dimming in software").font(.caption2).foregroundStyle(.secondary)
            }
        }
    }

    private var warmth: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Night warmth").font(.subheadline.weight(.medium))
                Spacer()
                Text("\(String(Int(m.nightKelvin)))K · \(Kelvin.label(m.nightKelvin))").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            }
            HStack(spacing: 8) {
                Image(systemName: "flame").foregroundStyle(.orange)
                Slider(value: Binding(get: { Kelvin.toSlider(m.nightKelvin) },
                                      set: { m.nightKelvin = (Kelvin.fromSlider($0) / 50).rounded() * 50 }),
                       in: 0...1) { editing in m.preview(holding: editing) }
                Image(systemName: "snowflake").foregroundStyle(.secondary)
            }
        }
    }

    private var looks: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Look").font(.subheadline.weight(.medium))
                Spacer()
                Text(m.look.blurb).font(.caption).foregroundStyle(.secondary)
            }
            HStack(spacing: 6) {
                ForEach(Look.allCases) { look in
                    let c = Kelvin.rgb(m.nightKelvin, look: look)
                    let selected = m.look == look
                    Button {
                        m.look = look
                        m.preview()
                    } label: {
                        VStack(spacing: 5) {
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(Color(red: c.r, green: c.g, blue: c.b))
                                .frame(height: 30)
                                .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .strokeBorder(selected ? Color.primary : Color.primary.opacity(0.1), lineWidth: selected ? 2 : 1))
                            Text(look.name)
                                .font(.caption2.weight(selected ? .semibold : .regular))
                                .foregroundStyle(selected ? .primary : .secondary)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private var sunRow: some View {
        HStack(spacing: 14) {
            Label(m.sunrise?.formatted(time) ?? "—", systemImage: "sunrise.fill")
            Label(m.sunset?.formatted(time) ?? "—", systemImage: "sunset.fill")
            Spacer()
            Button { m.usePreciseLocation() } label: {
                Label(m.locationName, systemImage: "location")
                    .symbolRenderingMode(.monochrome)
            }
            .buttonStyle(.plain)
            .help("Use my exact location")
        }
        .font(.caption)
        .symbolRenderingMode(.multicolor)
        .foregroundStyle(.secondary)
    }

    private var toggles: some View {
        VStack(alignment: .leading, spacing: 8) {
            row("Warm light at sunset", $m.warmEnabled)
            row("Extra dim below minimum", $m.extraDim)
            row("Open at login", $m.launchAtLogin)
        }
        .toggleStyle(.switch)
        .controlSize(.small)
    }

    private func row(_ title: String, _ value: Binding<Bool>) -> some View {
        Toggle(isOn: value) { Text(title).frame(maxWidth: .infinity, alignment: .leading) }
    }

    private var footer: some View {
        HStack {
            Button(m.isPaused ? "Resume" : "Pause for an hour") { m.togglePause() }
                .disabled(!m.warmEnabled)
            Spacer()
            Button("Quit") { m.quit() }
        }
        .controlSize(.small)
    }
}
