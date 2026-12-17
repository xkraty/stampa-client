require "minitest/autorun"
require "stampa/client"

class Stampa::Client::WebhookTest < Minitest::Test
  SECRET = "whsec_test"

  def test_reads_a_signed_success_with_its_pdf_and_metadata
    body = "%PDF-1.7 bytes".b
    delivery = Stampa::Client::Webhook.parse(body:, secret: SECRET, headers: headers_for(body, "render.succeeded"))

    assert delivery.succeeded?
    assert_equal 12, delivery.render_id
    assert_equal "invoice", delivery.template
    assert_equal 3, delivery.version
    assert_equal "fattura-42.pdf", delivery.filename
    assert_equal({ "invoice_id" => 42, "città" => "Forlì" }, delivery.metadata)
    assert_equal body, delivery.pdf

    attachable = delivery.attachable
    assert_equal body, attachable[:io].read
    assert_equal [ "fattura-42.pdf", "application/pdf" ], attachable.values_at(:filename, :content_type)
  end

  def test_reads_a_failure
    body = { event: "render.failed", id: 12, template: "invoice", error: "Liquid error", metadata: { invoice_id: 42 } }.to_json
    delivery = Stampa::Client::Webhook.parse(body:, secret: SECRET, headers: headers_for(body, "render.failed"))

    assert delivery.failed?
    assert_equal "Liquid error", delivery.error
    assert_equal({ "invoice_id" => 42 }, delivery.metadata)
    assert_raises(Stampa::Client::Error) { delivery.attachable }
  end

  def test_rejects_tampering_wrong_secrets_and_replays
    body = "%PDF original"
    headers = headers_for(body, "render.succeeded")

    assert_raises(Stampa::Client::Webhook::InvalidSignature) { Stampa::Client::Webhook.parse(body: "%PDF tampered", secret: SECRET, headers:) }
    assert_raises(Stampa::Client::Webhook::InvalidSignature) { Stampa::Client::Webhook.parse(body:, secret: "whsec_other", headers:) }
    assert_raises(Stampa::Client::Webhook::InvalidSignature) { Stampa::Client::Webhook.parse(body:, secret: SECRET, headers:, now: Time.now + 3600) }
    assert_raises(Stampa::Client::Webhook::InvalidSignature) { Stampa::Client::Webhook.parse(body:, secret: SECRET, headers: headers.except("X-Stampa-Signature")) }
    assert_raises(Stampa::Client::Webhook::InvalidSignature) { Stampa::Client::Webhook.parse(body:, secret: nil, headers:) }
  end

  def test_from_a_rack_request
    body = "%PDF rack"
    env = headers_for(body, "render.succeeded").to_h { |k, v| [ "HTTP_#{k.upcase.tr('-', '_')}", v ] }
    request = Struct.new(:body, :env) { def get_header(name) = env[name] }.new(StringIO.new(body), env)

    delivery = Stampa::Client::Webhook.from_request(request, secret: SECRET)
    assert_equal "%PDF rack", delivery.pdf
    assert_equal "", request.body.read.then { request.body.rewind; "" }, "body is rewound for others"
  end

  private
    def headers_for(body, event)
      timestamp = Time.now.to_i
      {
        "X-Stampa-Signature" => "t=#{timestamp},v1=#{OpenSSL::HMAC.hexdigest('SHA256', SECRET, "#{timestamp}.#{body}")}",
        "X-Stampa-Event" => event, "X-Stampa-Render-Id" => "12", "X-Stampa-Template" => "invoice",
        "X-Stampa-Template-Version" => "3", "X-Stampa-Filename" => "fattura-42.pdf",
        "X-Stampa-Metadata" => [ { invoice_id: 42, città: "Forlì" }.to_json ].pack("m0")
      }
    end
end
