# App Store listing

Copy each block into App Store Connect. `docs/APPSTORE.md` has the steps.

## App information

| Field | Value |
| --- | --- |
| Name | LatchPDF |
| Bundle ID | com.latchpdf.app |
| SKU | latchpdf-mac |
| Main language | English |
| Category | Productivity |
| Privacy policy | https://github.com/srikary12/latchpdf/blob/main/PRIVACY.md |
| Licence agreement | Apple's standard one |

Subtitle:

```text
Unlock, merge and sign offline
```

## Version 1.0

Promotional text:

```text
Unlock, merge, edit and sign PDFs without uploading them to a website. LatchPDF works entirely on your Mac, and has no permission to go online.
```

Description:

```text
LatchPDF unlocks, merges, edits and signs PDFs on your Mac. Your documents are never uploaded: the app has no permission to use the internet, so macOS blocks it from going online.

UNLOCK
Type the password you know and save a copy that opens without one. You can do several files at once.

MERGE AND EDIT
Combine PDFs and pictures into one file. Drag pages into order, rotate them or remove them. Add text, draw, highlight, or redact so that what's underneath is really gone. Save with a password if you like.

SIGN
Draw, type or import your signature once, then click to place it on any page. You can also add a digital signature, which shows if a file is changed later. Use a certificate you create in the app or one from a certificate authority.

VERIFY
Check who digitally signed a PDF and whether it has changed since.

POST-QUANTUM SIGNATURES (EXPERIMENTAL)
On macOS 26 or later, you can add a second signature designed to withstand quantum computers. Other PDF apps still check the standard part. PDF standards don't cover the post-quantum part yet, so only LatchPDF checks it.

GOOD TO KNOW
- LatchPDF can't find or guess a forgotten password.
- Text already in a PDF can't be edited in place. Erase it and type a replacement.
- Pages you redact or erase are saved as images, so their text can't be selected.
- Changing a digitally signed PDF removes its digital signatures.
- A certificate you create yourself shows that a file hasn't changed, but doesn't prove who you are.
- The app works offline, so it can't check whether a certificate has been revoked.

No account, no ads and no tracking. LatchPDF is open source, so anyone can check how it works.
```

Keywords:

```text
merge,unlock,sign,signature,redact,combine,password,verify,highlight,certificate,pages,edit,offline
```

| Field | Value |
| --- | --- |
| Support URL | A page showing a contact address. Not ready yet |
| Marketing URL | https://latchpdf.com, once it's live |
| Copyright | 2026 and your name |
| Screenshots | The four in `store/screenshots`, in number order |

## App privacy

Choose **No, we do not collect data from this app**. It has no network permission, analytics, ads or
third-party code.

## Notes for the reviewer

```text
No account or sign-in is needed, and the app works offline.

To try it: drop any PDF on Merge & Edit, double-click a page to add text or a highlight, then choose Save PDF. On the Sign tab, open a PDF, create a signature, and click the page to place it.

Unlock only removes a password the user already knows and types in. It does not guess, recover or bypass passwords.
```
