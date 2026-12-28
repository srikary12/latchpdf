import SwiftUI

// What both apps say about signing, checking and compressing, so they never disagree.

/// How the user wants a file digitally signed.
struct SigningChoice {
    enum Kind: CaseIterable { case standard, hybrid, postQuantum }
    var identity: String?
    var kind: Kind = IdentityStore.hasPostQuantum ? .hybrid : .standard
    var reason = ""
}

extension SigningChoice {
    /// Post-quantum keys are made in LatchPDF, so signing with only that key would drop an authority's
    /// confirmation of who you are.
    static func kinds(for identity: SigningIdentity?) -> [Kind] { identity?.source == .own ? Kind.allCases : [.standard, .hybrid] }
}

extension SigningChoice.Kind {
    var title: String {
        switch self {
        case .standard: return "Standard"
        case .hybrid: return "Hybrid: standard + post-quantum (recommended)"
        case .postQuantum: return "Post-quantum only"
        }
    }

    var explanation: String {
        guard IdentityStore.hasPostQuantum else {
            return "Post-quantum signing needs \(Device.system) 26 or later and a Secure Enclave."
        }
        switch self {
        case .standard: return "Made for today’s PDF apps. A future quantum computer could forge it."
        case .hybrid: return "Made for today’s PDF apps, plus an ML-DSA-65 signature designed to withstand quantum computers. For now, LatchPDF checks that part and other apps ignore it. Experimental."
        case .postQuantum: return "Signs with ML-DSA-65 alone. Most PDF apps can’t check it yet and may call it invalid. Experimental."
        }
    }
}

extension SigningIdentity {
    var label: String {
        switch source {
        case .own: return "\(info.name) (made in LatchPDF)"
        case .keychain: return "\(info.name) (keychain)"
        case .file: return "\(info.name) (file)"
        }
    }

    var explanation: String {
        info.isSelfIssued
            ? "Readers can tell the file hasn’t changed, but will show you as unconfirmed until they choose to trust your certificate."
            : "Issued by \(info.issuerName)."
    }
}

extension SignatureReport {
    var symbol: String {
        switch verdict { case .good: return "checkmark.seal.fill"; case .caution: return "exclamationmark.triangle.fill"; case .bad: return "xmark.octagon.fill" }
    }

    var tint: Color {
        switch verdict { case .good: return .green; case .caution: return .orange; case .bad: return .red }
    }

    var title: String {
        let who = certificate?.name
        switch integrity {
        case .altered: return "The signed content was changed. Don’t rely on this signature."
        case .forged: return "This signature is false\(who.map { ". It was not made by the certificate for “\($0)”" } ?? "")."
        case .unsupported: return "This signature couldn’t be checked"
        case .outdated: return "Signed as \(who ?? "unknown"), with outdated security"
        case .intact: break
        }
        if postQuantum == .broken { return "The post-quantum signature is false. Don’t rely on this file." }
        if later == .changes { return "Changed after \(who ?? "someone") signed" }
        if postQuantumKey == .missing { return "Signed as \(who ?? "unknown"), without the post-quantum part you’d expect" }
        if postQuantumKey == .different { return "Signed as \(who ?? "unknown"), with a different post-quantum key" }
        switch identity {
        case .you: return "Signed by you, \(who ?? "")"
        case .remembered(let n): return "Signed by \(n)"
        case .confirmed: return "Signed by \(who ?? "unknown")"
        case .selfMade, .unconfirmed, .notValidThen: return "Signed as \(who ?? "unknown"), not confirmed"
        }
    }

    var lines: [String] {
        var out: [String] = []
        switch integrity {
        case .unsupported(let why): return [why]
        case .altered, .forged: return []
        case .outdated: out.append("It relies on SHA-1, which can be faked, so it proves very little.")
        case .intact:
            switch later {
            case .nothing: out.append("Nothing has changed since it was signed.")
            case .signatures: out.append("Only more signatures have been added since.")
            case .changes: out.append("Something other than a signature was added afterwards. That can be harmless, such as a filled-in form, but this signature doesn’t cover it.")
            }
        }
        switch identity {
        case .you: out.append("This is one of your certificates.")
        case .remembered: out.append("You’ve remembered this certificate.")
        case .confirmed(let by): out.append("Identity confirmed by \(by), which this \(Device.name) trusts.")
        case .selfMade: out.append("The signer made this certificate, so nobody has confirmed who they are.")
        case .unconfirmed(let by): out.append("The certificate was issued by \(by), which this \(Device.name) doesn’t recognise.")
        case .notValidThen: out.append("The certificate wasn’t valid at the signing time.")
        }
        switch postQuantum {
        case .valid(let kind): out.append(isPostQuantumOnly ? "Signed with post-quantum security (\(kind))." : "Also signed with post-quantum security (\(kind)), and that checks out too.")
        case .needsNewerMac: out.append("It also has a post-quantum signature. Checking that part needs \(Device.system) 26 or later.")
        case .absent, .broken: break
        }
        switch postQuantumKey {
        case .missing: out.append("This signer’s post-quantum key was recorded when you remembered them, but this file doesn’t use it. They may have chosen a standard signature. If it matters, ask them.")
        case .different: out.append("It isn’t the post-quantum key recorded for this signer. They may have a new device or a new key. Ask them before relying on it.")
        case .matches: out.append("The post-quantum key matches the one on record.")
        case .notRecorded:
            if case .remembered = identity, postQuantum.isValid, !isPostQuantumOnly {
                out.append("Its post-quantum key isn’t on record yet. To record it, forget this signer and remember them again.")
            }
        }
        if let d = claimedDate { out.append("Signed \(d.formatted(date: .long, time: .shortened)), according to the signer’s computer.") }
        if let r = reason { out.append("Reason: \(r)") }
        return out
    }

    var canRemember: Bool {
        guard integrity == .intact, verdict != .bad else { return false }
        switch identity { case .selfMade, .unconfirmed: return true; default: return false }
    }
}

extension CertificateInfo {
    var groupedFingerprint: String {
        stride(from: 0, to: fingerprint.count, by: 4).map { i in String(fingerprint.dropFirst(i).prefix(4)) }.joined(separator: " ")
    }
}

extension CheckedFile {
    var summary: String {
        if let p = problem { return p }
        switch reports.count {
        case 0: return "This PDF isn’t digitally signed."
        case 1: return "1 digital signature"
        default: return "\(reports.count) digital signatures, oldest first"
        }
    }
}

func fileSize(_ bytes: Int) -> String { ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file) }

extension CompressFile {
    /// Common upload limits this file is over.
    var limits: [Int] {
        [100_000, 200_000, 500_000, 1_000_000, 2_000_000, 5_000_000, 10_000_000, 20_000_000].filter { $0 < data.count }
    }
}

extension CompressSettings.Mode {
    var title: String {
        switch self { case .high: return "High quality"; case .balanced: return "Balanced"; case .small: return "Small file"; case .size: return "Choose a size" }
    }
    var detail: String {
        switch self {
        case .high: return "Sharp enough to print"
        case .balanced: return "For email and everyday use"
        case .small: return "Pictures look softer"
        case .size: return "Fit under an upload limit"
        }
    }
}

extension CompressedFile {
    func percentSmaller(than file: CompressFile) -> Int { max(1, min(99, 100 - result.data.count * 100 / max(1, file.data.count))) }

    /// What to tell people about the result, and whether it's a warning.
    func notes(for file: CompressFile) -> [(text: String, warns: Bool)] {
        let r = result
        var out: [(String, Bool)] = []
        if case .target(let size) = choice, !r.reachedTarget {
            out.append(("LatchPDF can’t get this under \(fileSize(size)). This is the smallest it can go while keeping all the text and pages.", true))
        } else if r.unchanged {
            if case .target(let size) = choice { out.append(("This PDF is already under \(fileSize(size)).", false)) }
            else { out.append(("This PDF is already compact, so this option can’t make it smaller.", false)) }
        }
        if let dpi = r.dpi {
            out.append(dpi < 90 ? ("Small print in pictures and scans may be hard to read. Check the preview.", true)
                                : ("Only pictures and scans lose detail. Other text stays sharp.", false))
        } else if !r.unchanged { out.append(("Nothing looks different. Only unused data was removed.", false)) }
        if file.compressor.isSigned && !r.unchanged { out.append(("Compressing removes this PDF’s digital signature.", true)) }
        return out
    }
}
