# Making a download

`make dmg` packages LatchPDF as a `.dmg` in `dist/` that runs on both Apple silicon and Intel Macs.

Without an Apple certificate it makes a **test copy**. That's useful for checking the packaging, but macOS
blocks it on other Macs, so don't publish it.

## Set up once

You need a paid Apple Developer account and Xcode.

1. **Get a certificate.** In Xcode, open **Settings** and add your developer account. Choose
   **Manage Certificates**, click **+**, then **Developer ID Application**. Check that it's listed here:

   ```bash
   security find-identity -v -p codesigning
   ```

   Export a backup from Keychain Access and keep it somewhere safe. Anyone who has it can sign apps in your
   name, so never add it to this repository.

2. **Sign in to Apple's approval service.** At <https://account.apple.com>, create an app-specific password.
   Then run this, and enter your Apple Account email, that password and your Team ID when asked. They're
   saved in your keychain.

   ```bash
   xcrun notarytool store-credentials latchpdf
   ```

   Your Team ID is the code in brackets at the end of the certificate's name.

## Each release

1. Update `CFBundleShortVersionString` in `Resources/Info.plist` through a pull request, and merge it.
2. On an up-to-date `main`, run:

   ```bash
   make dmg
   ```

   It builds the app, signs it, waits for Apple to approve it, then checks the finished file. If Apple says
   no, it prints the reasons and stops.
3. Try the `.dmg` on a Mac that has never had LatchPDF. Download it through a browser, because macOS only
   runs its checks on downloaded files. It should open after one "downloaded from the internet" question.
4. Publish it on GitHub from the commit it was built from. The website and README always link to the newest
   release's `LatchPDF.dmg`, so keep that file name.

   ```bash
   cp "dist/LatchPDF 1.0.dmg" dist/LatchPDF.dmg
   gh release create v1.0 dist/LatchPDF.dmg --target "$(git rev-parse HEAD)" --title "LatchPDF 1.0" --generate-notes
   ```

## The app's ID

Downloads use `com.latchpdf.app`, and copies built with `make install` use `local.pdfdesk.app`.
macOS treats them as different apps, so each has its own saved signatures and certificates. The second ID
comes from the app's old name, PDF Desk. It stays, so that updating doesn't hide what people have saved.

**Never change the download's ID after publishing it.** Everyone's saved signatures and certificates would
seem to disappear.

To move yours from a built copy to the download, quit LatchPDF, open the download once and quit it again.
Then run this, and allow Terminal to access the other app's data if macOS asks. It won't replace anything
that's already there.

```bash
cp -Rnp ~/Library/Containers/local.pdfdesk.app/Data/Library/"Application Support"/{Signatures,Certificates} ~/Library/Containers/com.latchpdf.app/Data/Library/"Application Support"/
```
