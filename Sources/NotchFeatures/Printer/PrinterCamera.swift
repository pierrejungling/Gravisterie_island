// SPDX-License-Identifier: MIT
import AVFoundation
import CryptoKit
import Network
import NotchCore
import Observation
import Security
import SwiftUI

/// The printer's camera, live: its RTSPS stream on the local network, decoded by macOS. It runs
/// only while it's on screen.
@MainActor
@Observable
final class PrinterCamera {
    enum State: Equatable {
        case off, connecting, playing
        case failed(String)
    }

    private(set) var state = State.off
    @ObservationIgnored let layer: AVSampleBufferDisplayLayer = {
        let layer = AVSampleBufferDisplayLayer()
        layer.videoGravity = .resizeAspectFill
        return layer
    }()

    private struct Target: Equatable {
        var url: URL
        var code: String
        var serial: String
    }

    private enum Step { case describe, setup, play, playing }

    @ObservationIgnored private var target: Target?
    @ObservationIgnored private var connection: NWConnection?
    @ObservationIgnored private var buffer = Data()
    @ObservationIgnored private var step = Step.describe
    @ObservationIgnored private var sequence = 0
    @ObservationIgnored private var challenge: String?
    @ObservationIgnored private var base = ""
    @ObservationIgnored private var control = ""
    @ObservationIgnored private var session: String?
    @ObservationIgnored private var assembler = H264Assembler()
    @ObservationIgnored private var format: CMVideoFormatDescription?
    @ObservationIgnored private var formatSource: [Data] = []
    @ObservationIgnored private var watch: Task<Void, Never>?
    @ObservationIgnored private var lastFrame = Date.now

    func start(url: URL, code: String, serial: String) {
        let wanted = Target(url: url, code: code, serial: serial)
        guard wanted != target else { return }
        stop()
        target = wanted
        state = .connecting
        base = url.absoluteString
        step = .describe
        lastFrame = .now
        let connection = NWConnection(
            host: NWEndpoint.Host(url.host() ?? ""), port: NWEndpoint.Port(integerLiteral: UInt16(url.port ?? 322)),
            using: NWParameters(tls: Self.tls(for: serial)))
        self.connection = connection
        connection.stateUpdateHandler = { [weak self, weak connection] new in
            MainActor.assumeIsolated {
                guard let self, let connection, connection === self.connection else { return }
                switch new {
                case .ready:
                    self.request("DESCRIBE", self.base, ["Accept": "application/sdp"])
                    self.read(connection)
                case .waiting(let error), .failed(let error):
                    Log.features.info("Camera: \(error.localizedDescription, privacy: .public)")
                    self.fail(
                        "Caméra injoignable. Elle ne marche que sur le réseau de l'imprimante, avec « Réseau local » autorisé pour l'île."
                    )
                default: break
                }
            }
        }
        connection.start(queue: .main)
        watch = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(5))
                guard !Task.isCancelled, let self else { return }
                if Date.now.timeIntervalSince(lastFrame) > 12 { return fail("La caméra n'envoie plus d'image.") }
                // Keeps the session from timing out.
                if step == .playing { request("OPTIONS", base) }
            }
        }
    }

    func stop() {
        watch?.cancel()
        watch = nil
        if step == .playing, connection != nil { request("TEARDOWN", base) }
        connection?.cancel()
        connection = nil
        target = nil
        buffer = Data()
        challenge = nil
        session = nil
        format = nil
        formatSource = []
        step = .describe
        layer.sampleBufferRenderer.flush(removingDisplayedImage: true, completionHandler: nil)
        state = .off
    }

    /// After a failure the target is kept, so the same camera isn't tried again by itself.
    private func fail(_ message: String) {
        Log.features.notice("Camera stopped at step \(String(describing: self.step), privacy: .public): \(message, privacy: .public)")
        let kept = target
        stop()
        target = kept
        state = .failed(message)
    }

    func retry() {
        guard let kept = target else { return }
        target = nil
        start(url: kept.url, code: kept.code, serial: kept.serial)
    }

    /// The printer signs its own certificate. The first one met is remembered for this printer, and
    /// any other is refused after that, so the access code only ever goes to the same machine.
    /// The check runs off the main thread, so neither this nor its block belongs to the main actor:
    /// a block that did would stop the app the moment macOS called it.
    private nonisolated static func tls(for serial: String) -> NWProtocolTLS.Options {
        let options = NWProtocolTLS.Options()
        let key = "printer.camera.certificate.\(serial)"
        sec_protocol_options_set_verify_block(
            options.securityProtocolOptions,
            { @Sendable _, trust, done in
                let chain = SecTrustCopyCertificateChain(sec_trust_copy_ref(trust).takeRetainedValue()) as? [SecCertificate]
                guard let leaf = chain?.first else { return done(false) }
                let print = SHA256.hash(data: SecCertificateCopyData(leaf) as Data)
                    .map { String(format: "%02x", $0) }.joined()
                if let known = UserDefaults.standard.string(forKey: key) { return done(known == print) }
                UserDefaults.standard.set(print, forKey: key)
                done(true)
            }, DispatchQueue.global(qos: .userInitiated))
        return options
    }

    private func request(_ method: String, _ uri: String, _ headers: [String: String] = [:]) {
        guard let target else { return }
        sequence += 1
        var lines = ["\(method) \(uri) RTSP/1.0", "CSeq: \(sequence)", "User-Agent: GravisterieIsland/1.0"]
        if let session { lines.append("Session: \(session)") }
        if let challenge,
            let line = RTSP.authorization(
                challenge: challenge, method: method, uri: uri, user: "bblp", password: target.code)
        {
            lines.append("Authorization: \(line)")
        }
        lines += headers.map { "\($0.key): \($0.value)" }
        connection?.send(
            content: Data((lines.joined(separator: "\r\n") + "\r\n\r\n").utf8), completion: .contentProcessed { _ in })
    }

    private func read(_ connection: NWConnection) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 262_144) { [weak self] data, _, done, error in
            MainActor.assumeIsolated {
                guard let self, connection === self.connection else { return }
                if let data {
                    self.buffer += data
                    do {
                        while connection === self.connection, let piece = try RTSP.next(in: &self.buffer) {
                            switch piece {
                            case .video(0, let packet): self.take(packet)
                            case .video: break
                            case .response(let response): self.answer(response)
                            }
                        }
                    } catch { return self.fail("La caméra a envoyé un flux illisible.") }
                }
                guard connection === self.connection else { return }
                if done || error != nil { return self.fail("La caméra a coupé la connexion.") }
                self.read(connection)
            }
        }
    }

    private func answer(_ response: RTSP.Response) {
        if response.status == 401 {
            guard challenge == nil, let asked = response.headers["www-authenticate"], step == .describe else {
                return fail("La caméra a refusé le code d'accès.")
            }
            challenge = asked
            return request("DESCRIBE", base, ["Accept": "application/sdp"])
        }
        guard step != .playing else { return }
        guard response.status == 200 else { return fail("La caméra a répondu par une erreur (\(response.status)).") }
        switch step {
        case .describe:
            guard let video = RTSP.video(in: String(decoding: response.body, as: UTF8.self)), video.isH264 else {
                return fail("Le format vidéo de cette caméra n'est pas pris en charge.")
            }
            assembler = H264Assembler(parameterSets: video.parameterSets)
            base = response.headers["content-base"] ?? base
            control = RTSP.address(of: video.control, under: base)
            step = .setup
            request("SETUP", control, ["Transport": "RTP/AVP/TCP;unicast;interleaved=0-1"])
        case .setup:
            session = response.headers["session"]?.split(separator: ";").first.map(String.init)
            step = .play
            request("PLAY", base, ["Range": "npt=0.000-"])
        case .play: step = .playing
        case .playing: break
        }
    }

    private func take(_ packet: Data) {
        guard let frame = assembler.add(packet), let sps = assembler.sps, let pps = assembler.pps else { return }
        if formatSource != [sps, pps] {
            format = Self.format(sps: sps, pps: pps)
            formatSource = [sps, pps]
        }
        guard let format, let sample = Self.sample(frame.units, format: format) else { return }
        let renderer = layer.sampleBufferRenderer
        if renderer.status == .failed { renderer.flush() }
        renderer.enqueue(sample)
        lastFrame = .now
        if state != .playing {
            Log.features.notice("Camera playing")
            state = .playing
        }
    }

    nonisolated static func format(sps: Data, pps: Data) -> CMVideoFormatDescription? {
        var format: CMFormatDescription?
        sps.withUnsafeBytes { first in
            pps.withUnsafeBytes { second in
                let pointers = [
                    first.bindMemory(to: UInt8.self).baseAddress!, second.bindMemory(to: UInt8.self).baseAddress!,
                ]
                let sizes = [sps.count, pps.count]
                _ = CMVideoFormatDescriptionCreateFromH264ParameterSets(
                    allocator: nil, parameterSetCount: 2, parameterSetPointers: pointers, parameterSetSizes: sizes,
                    nalUnitHeaderLength: 4, formatDescriptionOut: &format)
            }
        }
        return format
    }

    /// One frame as macOS takes it: each unit after its length, to be shown at once.
    nonisolated static func sample(_ units: [Data], format: CMVideoFormatDescription) -> CMSampleBuffer? {
        var bytes = Data()
        for unit in units {
            var length = UInt32(unit.count).bigEndian
            bytes += Data(bytes: &length, count: 4) + unit
        }
        var block: CMBlockBuffer?
        guard
            CMBlockBufferCreateWithMemoryBlock(
                allocator: nil, memoryBlock: nil, blockLength: bytes.count, blockAllocator: nil,
                customBlockSource: nil, offsetToData: 0, dataLength: bytes.count, flags: 0, blockBufferOut: &block)
                == noErr, let block,
            bytes.withUnsafeBytes({
                CMBlockBufferReplaceDataBytes(
                    with: $0.baseAddress!, blockBuffer: block, offsetIntoDestination: 0, dataLength: bytes.count)
            }) == noErr
        else { return nil }
        var sample: CMSampleBuffer?
        var size = bytes.count
        guard
            CMSampleBufferCreateReady(
                allocator: nil, dataBuffer: block, formatDescription: format, sampleCount: 1, sampleTimingEntryCount: 0,
                sampleTimingArray: nil, sampleSizeEntryCount: 1, sampleSizeArray: &size, sampleBufferOut: &sample)
                == noErr, let sample
        else { return nil }
        if let list = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: true), CFArrayGetCount(list) > 0 {
            let entry = unsafeBitCast(CFArrayGetValueAtIndex(list, 0), to: CFMutableDictionary.self)
            CFDictionarySetValue(
                entry, Unmanaged.passUnretained(kCMSampleAttachmentKey_DisplayImmediately).toOpaque(),
                Unmanaged.passUnretained(kCFBooleanTrue).toOpaque())
        }
        return sample
    }
}

/// The camera's picture.
struct CameraPicture: NSViewRepresentable {
    let layer: AVSampleBufferDisplayLayer

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        view.layer = layer
        view.wantsLayer = true
        return view
    }

    func updateNSView(_ view: NSView, context: Context) {}
}
