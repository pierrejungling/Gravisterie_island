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
            Image(systemName: "printer.fill").font(.system(size: 22, weight: .medium)).foregroundStyle(.themeAccent)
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

    private var dashboard: some View {
        let status = printer.status
        let waiting = printer.line != .live || status.stage == .unknown
        return VStack(spacing: 8) {
            header
            HStack(alignment: .top, spacing: 12) {
                picture
                VStack(alignment: .leading, spacing: 7) {
                    Text(status.file.isEmpty ? (waiting ? "En attente des données" : "Aucun fichier") : status.file)
                        .themeFont(.body, size: 13, weight: .semibold)
                        .lineLimit(2)
                        .truncationMode(.middle)
                    if status.stage.isBusy || status.stage == .finished {
                        progress(status)
                    }
                    temperatures(status)
                    if !status.spools.isEmpty { spools(status.spools) }
                    Spacer(minLength: 0)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            if let problem = printer.problem {
                Text(problem).themeFont(.body, size: 11).foregroundStyle(.orange)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 2)
    }

    private var header: some View {
        HStack(spacing: 8) {
            Menu {
                ForEach(printer.devices) { device in
                    Button("\(device.name) · \(device.model)") { printer.choose(device) }
                }
                Divider()
                Button("Se déconnecter de Bambu Lab", role: .destructive) { printer.signOut() }
            } label: {
                Text(printer.device.map { "\($0.name)\($0.model.isEmpty ? "" : " · \($0.model)")" } ?? "Imprimante")
                    .themeFont(.body, size: 11.5, weight: .semibold)
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            Spacer(minLength: 0)
            state
        }
    }

    /// The job's state, or the line's while there's nothing from the printer.
    private var state: some View {
        let offline = printer.device?.online == false && printer.status.stage == .unknown
        let text =
            printer.line == .retrying
            ? "Reconnexion…" : printer.line == .connecting ? "Connexion…" : offline ? "Hors ligne" : printer.status.stage.title
        let color: Color =
            switch printer.status.stage {
            case .printing, .preparing: theme.color(.accent)
            case .paused, .failed: .orange
            case .finished: .green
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

    private var picture: some View {
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        return ZStack {
            shape.fill(.themeInk.opacity(0.07))
            if let cover = printer.cover {
                Image(nsImage: cover).resizable().aspectRatio(contentMode: .fit).transition(.opacity)
            } else {
                Image(systemName: "cube.transparent").font(.system(size: 26)).foregroundStyle(.themeSecondary)
            }
        }
        .frame(width: 118, height: 118)
        .clipShape(shape)
        .animation(.easeOut(duration: 0.2), value: printer.cover != nil)
        .accessibilityHidden(true)
    }

    private func progress(_ status: PrinterStatus) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("\(status.percent) %").themeFont(.display, size: 22, weight: .bold)
                    .monospacedDigit()
                    .contentTransition(.numericText())
                if status.stage.isBusy, let minutes = status.minutesLeft, let end = status.end {
                    Text("reste \(PrinterStatus.duration(minutes)) · fin vers \(PrinterStatus.clock(end))")
                        .themeFont(.body, size: 11)
                        .foregroundStyle(.themeSecondary)
                        .monospacedDigit()
                }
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
                        Capsule().fill(.themeAccent)
                            .frame(width: max(6, track.size.width * Double(status.percent) / 100))
                    }
            }
            .frame(height: 6)
            .accessibilityHidden(true)
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.25), value: status.percent)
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
        return HStack(spacing: 5) {
            ForEach(readings, id: \.0) { name, heat in
                VStack(alignment: .leading, spacing: 0) {
                    Text(name).themeFont(.body, size: 9.5).foregroundStyle(.themeSecondary)
                    Text(heat.target > 0 ? "\(heat.now)/\(heat.target)°" : "\(heat.now)°")
                        .themeFont(.body, size: 11.5, weight: .semibold)
                        .monospacedDigit()
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background { RoundedRectangle(cornerRadius: 7, style: .continuous).fill(.themeInk.opacity(0.07)) }
                .accessibilityElement(children: .combine)
            }
        }
    }

    private func spools(_ spools: [PrinterStatus.Spool]) -> some View {
        ScrollView(.horizontal) {
            HStack(spacing: 5) {
                ForEach(spools) { spool in
                    HStack(spacing: 5) {
                        Circle().fill(Self.color(spool.color))
                            .frame(width: 11, height: 11)
                            .overlay { Circle().strokeBorder(.themeInk.opacity(0.3), lineWidth: 0.5) }
                        Text(spool.type.isEmpty ? "?" : spool.type).themeFont(.body, size: 10.5, weight: .semibold)
                        if let remaining = spool.remaining {
                            Text("\(remaining) %").themeFont(.body, size: 10).foregroundStyle(.themeSecondary)
                                .monospacedDigit()
                        }
                    }
                    .padding(.horizontal, 8)
                    .frame(height: 22)
                    .background { Capsule().fill(.themeInk.opacity(0.07)) }
                    .accessibilityElement(children: .combine)
                }
            }
        }
        .scrollIndicators(.never)
    }

    static func color(_ hex: String) -> Color {
        guard hex.count >= 6, let value = Int(hex.prefix(6), radix: 16) else { return .gray }
        return Color(
            red: Double(value >> 16 & 0xFF) / 255, green: Double(value >> 8 & 0xFF) / 255,
            blue: Double(value & 0xFF) / 255)
    }
}
