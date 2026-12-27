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

3. **Check the key that signs updates.** The download updates itself with [Sparkle](https://sparkle-project.org), and only
   accepts updates signed with a private key kept in the owner's keychain. This prints the public half, which
   should match `UPDATE_KEY` in `release.sh`:

   ```bash
   "$(./sparkle.sh)/bin/generate_keys" --account latchpdf -p
   ```

   Back up the private key somewhere safe, such as a password manager, then delete the file. Anyone who has it could
   sign a fake update.

   ```bash
   "$(./sparkle.sh)/bin/generate_keys" --account latchpdf -x ~/Desktop/latchpdf-update-key.txt
   ```

   On a new Mac, use `-f` instead of `-x` to import it. If it's ever lost, Sparkle can move to a new key as long as the
   download is still signed with the same Developer ID and approved by Apple.

## Each release

1. Through a pull request, raise `CFBundleShortVersionString` in `Resources/Info.plist` and say what's new in
   `docs/notes/<version>.md`. People see those notes before they update, so keep them short. Merge it.
2. On an up-to-date `main`, run:

   ```bash
   make dmg
   ```

   It builds the app, signs it, waits for Apple to approve it, then checks the finished file. If Apple says
   no, it prints the reasons and stops. It also makes `dist/appcast.xml`, which tells existing copies about the update.
   If your Mac asks to use the update key, choose **Always Allow**.
3. Try the `.dmg` on a Mac that has never had LatchPDF. Download it through a browser, because macOS only
   runs its checks on downloaded files. It should open after one "downloaded from the internet" question.
4. Publish both files on GitHub, from the commit they were built from. Keep the names and the `v`, because the website and
   existing copies look for them. For version 1.1:

   ```bash
   cp "dist/LatchPDF 1.1.dmg" dist/LatchPDF.dmg
   gh release create v1.1 dist/LatchPDF.dmg dist/appcast.xml --target "$(git rev-parse HEAD)" --title "LatchPDF 1.1" --notes-file docs/notes/1.1.md
   ```

   That also updates latchpdf.com, which is where existing copies look.
5. In the previous version, choose **LatchPDF › Check for Updates…** and let it update.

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
