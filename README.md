# stampa-client

The Ruby client for [Stampa](https://stampa.campoli.me): transactional PDFs (invoices, receipts, certificates)
from templates you design once. Plain Ruby, no Rails needed, no dependencies.

```ruby
# Gemfile
gem "stampa-client"
```

```ruby
# config/initializers/stampa.rb
Stampa::Client.configure do |config|
  config.api_key = ENV.fetch("STAMPA_API_KEY")     # a key from your project's "API keys" page
  # config.url = "https://pdf.example.com"         # only for your own Stampa server (or STAMPA_URL)
end
```

```ruby
# Synchronous: the PDF comes back in the response. Stampa doesn't keep it (pass store: true to).
pdf = Stampa.pdf(:invoice, { number: "2026-42", customer: { name: "Rossi" }, lines: [...] })
invoice.pdf.attach(io: StringIO.new(pdf), filename: "fattura-2026-42.pdf", content_type: "application/pdf")
# `pdf` is the PDF's bytes as a String; StringIO lets Active Storage read it like a file.

Stampa.pdf(:invoice, data, version: 3)   # pin a template version
Stampa.templates                         # what this project can render, with sample data
```

## In the background, with a webhook

Stampa renders in its own job and POSTs the PDF to your app. Nothing is stored on Stampa's side:
if your app is down, Stampa retries (for about a day) and renders again each time.

```ruby
Stampa.render_later(:invoice, invoice.to_stampa_data,
                    webhook_url: "https://app.example.com/stampa/webhooks",
                    metadata: { invoice_id: invoice.id })
# => { "id" => 12, "status" => "pending", ... }   answered in a few ms
```

Receive it (set `config.webhook_secret` or `STAMPA_WEBHOOK_SECRET`, from the project's API keys page):

```ruby
# config/routes.rb
post "stampa/webhooks", to: "stampa_webhooks#create"

class StampaWebhooksController < ActionController::API
  def create
    delivery = Stampa::Client::Webhook.from_request(request)   # checks the signature and its age
    invoice = Invoice.find(delivery.metadata["invoice_id"])

    if delivery.succeeded?
      invoice.pdf.attach(delivery.attachable)   # the PDF, its filename and content type
    else
      Rails.logger.error("Stampa render #{delivery.render_id} failed: #{delivery.error}")   # template or data problem
    end
    head :ok
  rescue Stampa::Client::Webhook::InvalidSignature
    head :unauthorized
  end
end
```

Answer 2xx once you've handled it; anything else makes Stampa retry. `Stampa::Client.render_status(id)`
tells you where a render stands. In production, webhook URLs must be public https.

## Errors

| Error | When | What to do |
|---|---|---|
| `Stampa::Client::Unauthorized` | key missing, wrong or revoked | fix the key |
| `Stampa::Client::NotFound` | no such template, or none published | publish it in the admin UI |
| `Stampa::Client::TemplateError` | the template can't render this data | fix the template or the data |
| `Stampa::Client::Unavailable` | server or PDF engine down (retried `retries` times first) | retry later, e.g. from a job |

All inherit from `Stampa::Client::Error`. Render from a background job and let `Unavailable` retry:

```ruby
class InvoicePdfJob < ApplicationJob
  retry_on Stampa::Client::Unavailable, wait: :polynomially_longer, attempts: 10

  def perform(invoice)
    pdf = Stampa.pdf(:invoice, invoice.to_stampa_data)
    invoice.pdf.attach(io: StringIO.new(pdf), filename: "fattura-#{invoice.number}.pdf", content_type: "application/pdf")
  end
end
```

`delivery.pdf` is the PDF's bytes; `delivery.filename`, `delivery.template`, `delivery.version` and
`delivery.render_id` say what it is, and `delivery.metadata` is what you passed to `render_later`.

## Development

```sh
bundle exec rake test
```

## License

MIT, see [LICENSE](LICENSE).
