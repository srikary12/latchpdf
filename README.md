# LatchPDF

A Mac app that unlocks, merges, edits, compresses and signs PDFs entirely on your Mac. It used to be called PDF Desk.

- **Unlock**: drop in locked PDFs, type the password you know, save copies that open without one.
- **Merge & Edit**: drop in PDFs or images, drag pages into order, rotate or remove them, and
  double-click a page to add text, sign, draw, highlight, redact or erase. Save as one PDF,
  optionally with a password.

- **Compress**: pick a quality, or type the size you need, such as 500 KB. Compare the result with the
  original before you save. Text, links and forms are kept; only pictures and scans lose detail.

- **Sign**: draw, type or import your signature once, then click to place it on any page. Add a
  certificate-based digital signature too, with optional post-quantum protection. Signatures are
  saved only on your Mac.

- **Verify**: check who digitally signed a PDF and whether it has changed since.

**Move To** sends a file from one tab to the next, so you can unlock, edit and sign it in one go
without saving a copy at each step.

Originals are only changed if you choose to save over them. The app is sandboxed without network
permission (`Resources/LatchPDF.entitlements`), so macOS blocks it from going online. The website's download also
includes [Sparkle](https://sparkle-project.org), whose separate programs fetch new versions.
See the [privacy policy](PRIVACY.md).

## Install

[Download LatchPDF](https://github.com/srikary12/latchpdf/releases/latest/download/LatchPDF.dmg), open it and drag the app to
Applications. It needs macOS 14 or later, and Apple has checked it for known malware.

### Build it yourself

You need macOS 14 or later and Apple's free Command Line Tools (`xcode-select --install`).

    git clone https://github.com/srikary12/latchpdf.git
    cd latchpdf
    make install

This builds the app on your Mac and puts it in Applications. It keeps its saved signatures and certificates
separately from the download ([how to move them](docs/RELEASING.md#the-apps-id)).

To update, quit LatchPDF, then run `git pull && make install`. To remove it, run `make uninstall`.

## Development

    make build   # builds "LatchPDF.app" in this folder
    make test    # runs the PDF engine tests
    make dmg     # packages a download, see docs/RELEASING.md
    make appstore # packages it for the Mac App Store, see docs/APPSTORE.md

    make iphone      # opens the iPhone app in the simulator
    make test-iphone # runs the same engine tests on a simulated iPhone

The iPhone app is in `iPhone/` and isn't released yet. It has its own screens and shares the engine in `Sources/`. It needs
Xcode with its iOS platform, and runs on iOS 18 or later.

To check the app by hand, follow [docs/TESTING.md](docs/TESTING.md).

`main` is protected, so changes go through a pull request. Each one is built and tested automatically on
macOS 26 (Apple silicon and Intel) and macOS 15.

## Problems and ideas

[Open an issue](https://github.com/srikary12/latchpdf/issues/new/choose). Issues are public, so don't attach
private documents. For security problems, use the private option on that page.

## Limits

- Existing text can't be edited in place: erase it and type a replacement.
- Pages with redacted or erased areas are saved as images, so their text can't be selected.
- The Sign tool places a picture of your signature, which someone with a PDF editor could copy. For
  proof that a file hasn't changed, add a digital signature as well.
- Compressing can't always reach a very small size, because it never removes text or pages. It converts the
  pictures it shrinks to screen colours (RGB), so keep the original for professional printing.
- Editing, merging, compressing or unlocking a PDF removes its digital signatures. Signing it again in the
  Sign tab doesn't, as long as you don't place anything on its pages.
- New passwords must use plain English letters, numbers and symbols.

## Digital signatures

Drop a PDF on the **Sign** tab to sign it or the **Verify** tab to check it, or turn on **Add a digital signature** when
saving from Merge & Edit. You can sign with:

- a certificate you create in LatchPDF, with its key kept in your Mac's Secure Enclave
- a certificate in your keychain, or a `.p12` file from a certificate authority

A certificate you create yourself proves a file hasn't changed, but not who you are. Readers will show
you as unconfirmed until they trust it. For signatures that others recognise automatically, use a
certificate from an authority they trust.

You choose the kind of signature each time:

| | Works in other PDF apps | Designed to withstand quantum computers |
| --- | --- | --- |
| Standard (ECDSA or RSA) | Yes | No |
| **Hybrid** (standard + ML-DSA-65) | Yes, they check the standard part | Yes, checked by LatchPDF |
| Post-quantum only (ML-DSA-65) | Mostly not yet | Yes |

When you remember a signer, LatchPDF also records their post-quantum key. It then warns you if a later
file from them leaves that part out or uses a different key.

**Post-quantum signing is experimental** and needs macOS 26 or later. It uses ML-DSA-65 (FIPS 204).
PDF standards don't define it yet; the hybrid format is open and documented in
[docs/SIGNATURES.md](docs/SIGNATURES.md).

Because the app can't go online, it can't check whether a certificate has been revoked or add a
trusted timestamp. Signing times come from the signer's own clock. This code hasn't had an independent
security review, so don't rely on it alone where a signature has legal or financial consequences.

## License

[MIT](LICENSE)
