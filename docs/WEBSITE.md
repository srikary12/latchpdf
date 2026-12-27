# latchpdf.com

The website is the plain files in `site/`, with nothing to build. Cloudflare hosts it and forwards support email.

## Email

In the Cloudflare dashboard, open **Compute**, **Email Service**, then **Email Routing**.

1. Choose **Onboard Domain**, pick `latchpdf.com` and accept the DNS records.
2. Under **Destination Addresses**, add the inbox to forward to. Open the email Cloudflare sends there and confirm it.
3. Under **Routing Rules** for `latchpdf.com`, create a rule: `support`, **Send to an email**, and that inbox.
4. Send a test from a different email account. Check the spam folder too.

Forwarding only receives mail. Replies come from the inbox's own address unless you set up sending separately.

## Publishing

1. In **Workers & Pages**, choose **Create application**, **Get started**, then **Drag and drop your files**. Name it
   `latchpdf`, drop in the
   `site` folder and deploy.
2. In the project's **Custom domains**, add `latchpdf.com`.
3. Check that <https://latchpdf.com/support> opens.

For later changes, create a new deployment in the same project and drop in the folder again.
