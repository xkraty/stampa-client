# Changelog

## 0.1.0

- `Stampa.pdf(:invoice, data)` renders and returns the PDF.
- `Stampa.render_later(:invoice, data, webhook_url:, metadata:)` renders in the background and POSTs the PDF to your app.
- `Stampa::Client::Webhook.from_request(request)` checks a webhook's signature and reads it; `delivery.attachable` goes
  straight into Active Storage's `attach`.
- `Stampa.templates`, `Stampa::Client.render_status(id)`.
- Talks to the hosted Stampa by default; `config.url` or `STAMPA_URL` for your own server.
