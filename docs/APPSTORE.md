# Releasing on the Mac App Store

`make appstore` packages LatchPDF as a `.pkg` in `dist/` for uploading to Apple. It's separate from the `.dmg`
download in [RELEASING.md](RELEASING.md), but uses the same app ID, `com.latchpdf.app`.

Without a provisioning profile it makes a **test package**. That checks the packaging, but Apple won't accept it.

## Set up once

You need a paid Apple Developer account and Xcode, with two certificates in your keychain: **Apple Distribution**
and **Mac Installer Distribution**.

1. **Accept Apple's agreement.** In [App Store Connect](https://appstoreconnect.apple.com), open **Business** and
   sign anything that's waiting. A free app doesn't need bank or tax details.

2. **Register the app ID.** In [Identifiers](https://developer.apple.com/account/resources/identifiers/list), click
   **+** and choose **App IDs**, then **App**. Enter `LatchPDF` as the description, choose **Explicit**, and enter
   `com.latchpdf.app`. LatchPDF doesn't need any extra capabilities.

3. **Create a provisioning profile.** In [Profiles](https://developer.apple.com/account/resources/profiles/list),
   click **+** and choose **Mac App Store Connect**. Pick the app ID, then your **Apple Distribution**
   certificate. Name it `LatchPDF App Store` and download it. Save it in this folder as
   `private/LatchPDF.provisionprofile`. Git ignores `private/`.

4. **Create the app's page.** In App Store Connect, open **Apps**, click **+**, then **New App**. Choose
   **macOS** and fill in the name, language, bundle ID and SKU from [the listing](../store/listing.md).

5. **Fill in the listing** from the same file, and add the screenshots. Then set the price, the countries and
   the age rating.

## Each release

1. Update `CFBundleShortVersionString` in `Resources/Info.plist` through a pull request, add that version's text and
   screenshots to [the listing](../store/listing.md), and merge it.
2. On an up-to-date `main`, run `make appstore`.
3. Open Apple's **Transporter** app, sign in, add the `.pkg` and click **Deliver**. Apple checks it and emails you
   if there's a problem.
4. Install that build through **TestFlight** and try it. A `.pkg` signed for the App Store can't be tested properly
   before it's uploaded.
5. Choose the build on the version's page and submit it for review.

Each upload needs a higher build number. The script uses the number of commits on `main`, so to upload again, merge
a change first.

## Encryption questions

Apple asks about encryption with each build. The answers are a legal declaration, so whoever owns the account
should give them. These facts may help:

- All encryption, hashing and signing is done by macOS (PDFKit, CryptoKit and Security). LatchPDF doesn't include
  its own encryption algorithms.
- It opens and saves password-protected PDFs, and creates and checks digital signatures.
- It never sends anything over a network.

If Apple says no documents are needed, it explains how to record that in `Info.plist` so it stops asking.

## Paid features later

App Store rules don't allow licence keys. Paid features in this version have to use Apple's in-app purchase.
