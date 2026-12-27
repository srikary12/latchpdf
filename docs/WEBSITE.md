# latchpdf.com

The website is the plain files in `site/`, with nothing to build. Cloudflare hosts it and forwards support email.

## Publishing

Merging a change to `site/` into `main` publishes it. To publish again without a change, open **Actions** on GitHub,
choose **Website**, then **Run workflow**. It stops if the download link doesn't work, and checks the live site
afterwards.

`wrangler.jsonc` holds the Cloudflare settings, including the domain.

### Set up once

1. In Cloudflare, open **Account API tokens** and choose **Create Token**. Under **Permission policies**, open
   **Custom** and pick **Edit Cloudflare Workers**. Limit it to your account and `latchpdf.com`.
2. In this repository on GitHub, open **Settings**, **Secrets and variables**, then **Actions**. Add two repository
   secrets:
   - `CLOUDFLARE_API_TOKEN`: the token
   - `CLOUDFLARE_ACCOUNT_ID`: the account ID shown on Cloudflare's **Workers & Pages** page

Never put the token in a file, an issue or a chat. If it leaks, delete it in Cloudflare and create another.

## Email

In the Cloudflare dashboard, open **Compute**, **Email Service**, then **Email Routing**.

1. Choose **Onboard Domain**, pick `latchpdf.com` and accept the DNS records.
2. Under **Destination Addresses**, add the inbox to forward to. Open the email Cloudflare sends there and confirm it.
3. Under **Routing Rules** for `latchpdf.com`, create a rule: `support`, **Send to an email**, and that inbox.
4. Send a test from a different email account. Check the spam folder too.

Forwarding only receives mail. Replies come from the inbox's own address unless you set up sending separately.
