// SPDX-License-Identifier: MIT
import AppKit
import NotchTheme
import SwiftUI

/// The printer tab: signing in to Bambu Lab, then the job on the plate.
struct PrinterView: View {
    @Bindable var printer: PrinterFeature

    @Environment(\.theme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Group {
            if printer.account == nil {
                signIn.transition(.opacity)
            } else {
                dashboard.transition(.opacity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .animation(.easeOut(duration: 0.2), value: printer.account == nil)
    }

    private var signIn: some View {
        VStack(spacing: 9) {
            BambuMark().fill(Self.green).frame(width: 20, height: 26).accessibilityHidden(true)
            Text("Suis ton imprimante").themeFont(.display, size: 15, weight: .bold)
            Text(
                printer.step == .email
                    ? "Connecte ton compte Bambu Lab. Il t'envoie un code par mail : pas de mot de passe à taper ici."
                    : "Tape le code reçu à \(printer.email). L'île peut se fermer pendant que tu le cherches."
            )
            .themeFont(.body, size: 11)
            .foregroundStyle(.themeSecondary)
            .multilineTextAlignment(.center)
            .frame(maxWidth: 360)
            HStack(spacing: 6) {
                if printer.step == .email {
                    ShelfField(placeholder: "Adresse mail du compte", text: $printer.email)
                        .onSubmit(printer.requestCode)
                    ShelfChip(
                        symbol: "paperplane.fill", title: printer.working ? "Envoi…" : "Recevoir le code",
                        prominent: true, perform: printer.requestCode)
                } else {
                    ShelfField(placeholder: "Code à 6 chiffres", text: $printer.code)
                        .onSubmit(printer.signIn)
                    ShelfChip(symbol: "chevron.left", title: "Retour", perform: printer.back)
                    ShelfChip(
                        symbol: "checkmark", title: printer.working ? "Connexion…" : "Se connecter",
                        prominent: true, perform: printer.signIn)
                }
            }
            .frame(maxWidth: 420)
            .disabled(printer.working)
            if let problem = printer.problem {
                Text(problem).themeFont(.body, size: 11).foregroundStyle(.orange)
                    .multilineTextAlignment(.center)
            }
        }
        .padding(12)
    }

    /// Bambu's green, as its own app and the iPhone's live activity show a print.
    static let green = Color(red: 0.19, green: 0.76, blue: 0.33)

    /// The whole tab: the picture as large as it fits, the job beside it, the spools across the foot.
    private var dashboard: some View {
        GeometryReader { space in
            let status = printer.status
            let roomy = space.size.height >= 270
            let spoolRow: CGFloat = status.spools.isEmpty ? 0 : roomy ? 82 : 56
            let middle = max(space.size.height - 22 - 8 - (spoolRow > 0 ? spoolRow + 8 : 0), 90)
            VStack(spacing: 8) {
                header.frame(height: 22)
                HStack(alignment: .top, spacing: 12) {
                    media
                        .frame(width: min(max(middle * 1.45, 150), space.size.width * 0.58), height: middle)
                    job(status, roomy: middle >= 170)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                }
                .frame(height: middle)
                if spoolRow > 0 { spools(status, tall: roomy).frame(height: spoolRow) }
            }
        }
        .padding(.horizontal, 2)
    }

    private func job(_ status: PrinterStatus, roomy: Bool) -> some View {
        let waiting = printer.line != .live || status.stage == .unknown
        return VStack(alignment: .leading, spacing: roomy ? 10 : 5) {
            Text(status.file.isEmpty ? (waiting ? "En attente des données" : "Aucun fichier") : status.file)
                .themeFont(.body, size: 13, weight: .semibold)
                .lineLimit(roomy ? 2 : 1)
                .truncationMode(.middle)
            if status.stage.isBusy || status.stage == .finished { progress(status, roomy: roomy) }
            temperatures(status)
            if let problem = printer.problem {
                Text(problem).themeFont(.body, size: 11).foregroundStyle(.orange)
            }
        }
    }

    private var header: some View {
        HStack(spacing: 8) {
            Menu {
                ForEach(printer.devices) { device in
                    Button("\(device.name) · \(device.model)") { printer.choose(device) }
                }
                Divider()
                LingerPicker(printer: printer)
                Divider()
                Button("Se déconnecter de Bambu Lab", role: .destructive) { printer.signOut() }
            } label: {
                Text(printer.device.map { "\($0.name)\($0.model.isEmpty ? "" : " · \($0.model)")" } ?? "Imprimante")
                    .themeFont(.body, size: 11.5, weight: .semibold)
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            Spacer(minLength: 0)
            studioButton
            state
        }
    }

    /// Opens Bambu Studio, where the print is prepared and sent; in words where there is room.
    private var studioButton: some View {
        ViewThatFits(in: .horizontal) {
            ShelfChip(symbol: "arrow.up.forward.app", title: "Bambu Studio", perform: printer.openStudio)
            ShelfIconButton(symbol: "arrow.up.forward.app", label: "Ouvrir Bambu Studio", perform: printer.openStudio)
        }
        .disabled(!printer.studioInstalled)
        .help(printer.studioInstalled ? "Ouvrir Bambu Studio" : "Bambu Studio n'est pas installé")
    }

    /// The job's state, or the line's while there's nothing from the printer.
    private var state: some View {
        let offline = printer.device?.online == false && printer.status.stage == .unknown
        let text =
            printer.line == .retrying
            ? "Reconnexion…" : printer.line == .connecting ? "Connexion…" : offline ? "Hors ligne" : printer.status.stage == .unknown ? printer.status.stage.title : printer.status.word
        let color: Color =
            switch printer.status.stage {
            case .printing, .preparing: Self.green
            case .paused, .failed: .orange
            case .finished: Self.green
            default: theme.color(.ink).opacity(0.6)
            }
        return HStack(spacing: 5) {
            Circle().fill(printer.line == .live ? color : theme.color(.ink).opacity(0.35)).frame(width: 6, height: 6)
            Text(text).themeFont(.body, size: 11, weight: .semibold)
        }
        .padding(.horizontal, 9)
        .frame(height: 22)
        .background { Capsule().fill(.themeInk.opacity(0.08)) }
    }

    private var media: some View {
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        return ZStack {
            shape.fill(printer.showsCamera ? Color.black : theme.color(.ink).opacity(0.07))
            if printer.showsCamera {
                cameraContent.transition(.opacity)
            } else if let cover = printer.cover {
                Image(nsImage: cover).resizable().aspectRatio(contentMode: .fit).padding(6).transition(.opacity)
            } else {
                Image(systemName: "cube.transparent").font(.system(size: 34)).foregroundStyle(.themeSecondary)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipShape(shape)
        .overlay(alignment: .bottomLeading) { mediaSwitch.padding(6) }
        .overlay { shape.strokeBorder(.themeInk.opacity(0.1), lineWidth: 1) }
        .animation(.easeOut(duration: 0.2), value: printer.showsCamera)
        .animation(.easeOut(duration: 0.2), value: printer.cover != nil)
    }

    @ViewBuilder private var cameraContent: some View {
        if printer.status.camera != nil {
            ZStack {
                CameraPicture(layer: printer.camera.layer)
                    .opacity(printer.camera.state == .playing ? 1 : 0)
                    .accessibilityLabel("Caméra de l'imprimante")
                switch printer.camera.state {
                case .connecting, .off:
                    VStack(spacing: 6) {
                        ProgressView().controlSize(.small)
                        Text("Connexion à la caméra").themeFont(.body, size: 11)
                    }
                    .foregroundStyle(.white.opacity(0.75))
                case .failed(let message):
                    note(message) { ShelfChip(symbol: "arrow.clockwise", title: "Réessayer", perform: printer.camera.retry) }
                case .playing: EmptyView()
                }
            }
        } else {
            note(
                printer.status.cameraAddress == nil
                    ? "L'imprimante n'a pas encore donné l'adresse de sa caméra."
                    : "Active « LAN Only Liveview » sur l'écran de l'imprimante, dans les réglages réseau."
            ) { EmptyView() }
        }
    }

    private func note(_ message: String, @ViewBuilder action: () -> some View) -> some View {
        VStack(spacing: 8) {
            Image(systemName: "video.slash").font(.system(size: 20, weight: .medium))
            Text(message).themeFont(.body, size: 11).multilineTextAlignment(.center)
            action()
        }
        .foregroundStyle(.white.opacity(0.8))
        .environment(\.colorScheme, .dark)
        .padding(.horizontal, 14)
        .padding(.bottom, 24)
    }

    private var mediaSwitch: some View {
        HStack(spacing: 2) {
            side("cube", "Modèle", camera: false)
            side("video.fill", "Caméra", camera: true)
        }
        .padding(2)
        .background { Capsule().fill(.black.opacity(0.6)) }
    }

    private func side(_ symbol: String, _ title: String, camera: Bool) -> some View {
        let chosen = printer.showsCamera == camera
        return Button {
            printer.showsCamera = camera
        } label: {
            HStack(spacing: 4) {
                Image(systemName: symbol).font(.system(size: 9, weight: .semibold))
                Text(title).themeFont(.body, size: 10.5, weight: .semibold)
            }
            .foregroundStyle(chosen ? .black : .white.opacity(0.8))
            .padding(.horizontal, 9)
            .frame(height: 20)
            .background { if chosen { Capsule().fill(.white) } }
            .contentShape(Capsule())
        }
        .buttonStyle(PlayerPressStyle(diameter: 0))
        .accessibilityAddTraits(chosen ? .isSelected : [])
    }

    private func progress(_ status: PrinterStatus, roomy: Bool) -> some View {
        VStack(alignment: .leading, spacing: roomy ? 7 : 3) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("\(status.percent) %").themeFont(.display, size: roomy ? 38 : 22, weight: .bold)
                    .monospacedDigit()
                    .contentTransition(.numericText())
                Spacer(minLength: 0)
                if status.layers > 0 {
                    Text("couche \(status.layer)/\(status.layers)")
                        .themeFont(.body, size: 11)
                        .foregroundStyle(.themeSecondary)
                        .monospacedDigit()
                }
            }
            GeometryReader { track in
                Capsule().fill(.themeInk.opacity(0.12))
                    .overlay(alignment: .leading) {
                        Capsule().fill(Self.green)
                            .frame(width: max(8, track.size.width * Double(status.percent) / 100))
                    }
            }
            .frame(height: roomy ? 8 : 6)
            .accessibilityHidden(true)
            if status.stage.isBusy, let minutes = status.minutesLeft, let end = status.end {
                // As on the iPhone's lock screen: what's left at one end, the end time at the other.
                HStack {
                    figure("Temps restant", PrinterStatus.duration(minutes), alignment: .leading, roomy: roomy)
                    Spacer(minLength: 6)
                    figure("Fin prévue", PrinterStatus.clock(end), alignment: .trailing, roomy: roomy)
                }
            }
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.25), value: status.percent)
    }

    private func figure(_ name: String, _ value: String, alignment: HorizontalAlignment, roomy: Bool) -> some View {
        VStack(alignment: alignment, spacing: 0) {
            if roomy { Text(name).themeFont(.body, size: 10).foregroundStyle(.themeSecondary) }
            Text(value).themeFont(.body, size: roomy ? 16 : 11.5, weight: .semibold).monospacedDigit()
        }
        .accessibilityElement(children: .combine)
    }

    private func temperatures(_ status: PrinterStatus) -> some View {
        var readings: [(String, PrinterStatus.Heat)] = []
        if status.nozzles.count > 1 {
            if let left = status.nozzles[1] { readings.append(("Buse G", left)) }
            if let right = status.nozzles[0] { readings.append(("Buse D", right)) }
        } else if let nozzle = status.nozzles.values.first {
            readings.append(("Buse", nozzle))
        }
        if let bed = status.bed { readings.append(("Plateau", bed)) }
        if let chamber = status.chamber { readings.append(("Enceinte", chamber)) }
        return LazyVGrid(columns: [GridItem(.adaptive(minimum: 96), spacing: 5)], spacing: 5) {
            ForEach(readings, id: \.0) { name, heat in
                HStack(spacing: 4) {
                    Text(name).themeFont(.body, size: 10).foregroundStyle(.themeSecondary)
                    Spacer(minLength: 2)
                    Text("\(heat.now)°").themeFont(.body, size: 12, weight: .semibold)
                    if heat.target > 0 {
                        Text("/\(heat.target)").themeFont(.body, size: 10).foregroundStyle(.themeSecondary)
                    }
                }
                .monospacedDigit()
                .lineLimit(1)
                .padding(.horizontal, 8)
                .frame(height: 24)
                .background { RoundedRectangle(cornerRadius: 7, style: .continuous).fill(.themeInk.opacity(0.07)) }
                .accessibilityElement(children: .combine)
            }
        }
    }

    /// One card per spool, sharing the width: a ring in the filament's color, filled with what's
    /// left, the figure inside it. The spool feeding a nozzle is ringed in green.
    private func spools(_ status: PrinterStatus, tall: Bool) -> some View {
        HStack(spacing: 5) {
            ForEach(status.spools) { spool in
                let feeding = status.stage.isBusy && status.feeding.contains(spool.id)
                let card = RoundedRectangle(cornerRadius: 10, style: .continuous)
                let layout = tall ? AnyLayout(VStackLayout(spacing: 4)) : AnyLayout(HStackLayout(spacing: 5))
                layout {
                    spoolRing(spool, side: tall ? 50 : 32)
                    Text(spool.type.isEmpty ? "?" : spool.type)
                        .themeFont(.body, size: tall ? 11 : 10, weight: .semibold)
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                }
                .padding(.horizontal, 3)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background { card.fill(.themeInk.opacity(feeding ? 0.12 : 0.06)) }
                .overlay { if feeding { card.strokeBorder(Self.green.opacity(0.85), lineWidth: 1.5) } }
                .help("\(spool.type) · emplacement \(Self.slotName(spool))\(feeding ? " · en cours d'utilisation" : "")")
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(spool.type) \(spool.remaining.map { "\($0) %" } ?? "quantité inconnue")")
            }
        }
    }

    private func spoolRing(_ spool: PrinterStatus.Spool, side: CGFloat) -> some View {
        let fill = Double(spool.remaining ?? 100) / 100
        let width = side * 0.13
        return ZStack {
            Circle().stroke(.themeInk.opacity(0.12), lineWidth: width)
            // A light edge under the color, so black filament shows on a dark panel.
            Circle().trim(from: 0, to: fill)
                .stroke(.themeInk.opacity(0.45), style: StrokeStyle(lineWidth: width + 1.6, lineCap: .butt))
                .rotationEffect(.degrees(-90))
            Circle().trim(from: 0, to: fill)
                .stroke(Self.color(spool.color), style: StrokeStyle(lineWidth: width, lineCap: .butt))
                .rotationEffect(.degrees(-90))
            if let remaining = spool.remaining {
                Text("\(remaining)").themeFont(.body, size: side * 0.3, weight: .bold).monospacedDigit()
            } else {
                Text("–").themeFont(.body, size: side * 0.3, weight: .bold).foregroundStyle(.themeSecondary)
            }
        }
        .frame(width: side - width, height: side - width)
        .padding(width / 2)
    }

    /// "A1", as the printer names a unit and a slot.
    static func slotName(_ spool: PrinterStatus.Spool) -> String {
        guard spool.unit < 4, let letter = UnicodeScalar(65 + spool.unit) else { return "\(spool.slot + 1)" }
        return "\(Character(letter))\(spool.slot + 1)"
    }

    static func color(_ hex: String) -> Color {
        guard hex.count >= 6, let value = Int(hex.prefix(6), radix: 16) else { return .gray }
        return Color(
            red: Double(value >> 16 & 0xFF) / 255, green: Double(value >> 8 & 0xFF) / 255,
            blue: Double(value & 0xFF) / 255)
    }
}

/// How long a print's result stays in the closed notch; in Settings and in the tab's menu.
struct LingerPicker: View {
    @Bindable var printer: PrinterFeature

    var body: some View {
        Picker("Après la fin, garder la live activity", selection: $printer.lingerMinutes) {
            ForEach(PrinterFeature.lingerChoices, id: \.self) { minutes in
                Text(minutes == 0 ? "Pas du tout" : "\(minutes) minutes").tag(minutes)
            }
        }
    }
}

struct PrinterSettings: View {
    let printer: PrinterFeature

    var body: some View {
        LingerPicker(printer: printer)
        Text("Une nouvelle impression remplace tout de suite le résultat de la précédente.")
            .font(.caption)
            .foregroundStyle(.secondary)
    }
}
