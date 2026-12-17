require "minitest/autorun"
require "socket"
require "stampa/client"

class Stampa::ClientTest < Minitest::Test
  def setup
    Stampa::Client.reset!
    Stampa::Client.configure { |c| c.api_key = "stp_test"; c.retries = 1 }
  end

  def test_talks_to_the_hosted_stampa_unless_told_otherwise
    skip "STAMPA_URL is set" if ENV["STAMPA_URL"]
    assert_equal "https://stampa.campoli.me", Stampa::Client.config.url
  end

  def test_pdf_posts_json_with_the_key_and_returns_bytes
    serve([ [ 200, "application/pdf", "%PDF-1.7 ok" ] ]) do |url, requests|
      Stampa::Client.config.url = url
      pdf = Stampa.pdf(:invoice, { number: "42" }, version: 3)

      assert_equal "%PDF-1.7 ok", pdf
      assert_equal Encoding::BINARY, pdf.encoding
      request = requests.pop
      assert_match %r{\APOST /v1/render HTTP/1.1}, request
      assert_match(/Authorization: Bearer stp_test/i, request)
      assert_equal({ "template" => "invoice", "data" => { "number" => "42" }, "version" => 3 },
                   JSON.parse(request.split("\r\n\r\n", 2).last))
    end
  end

  def test_errors_map_to_classes
    { 401 => Stampa::Client::Unauthorized, 404 => Stampa::Client::NotFound, 422 => Stampa::Client::TemplateError }.each do |status, klass|
      serve([ [ status, "application/json", %({"error":"x","message":"nope #{status}"}) ] ]) do |url, _|
        Stampa::Client.config.url = url
        error = assert_raises(klass) { Stampa.pdf(:invoice) }
        assert_equal "nope #{status}", error.message
        assert_equal status, error.status
      end
    end
  end

  def test_server_errors_are_retried_then_raised
    serve([ [ 502, "application/json", %({"message":"down"}) ], [ 200, "application/pdf", "%PDF ok" ] ]) do |url, _|
      Stampa::Client.config.url = url
      assert_equal "%PDF ok", Stampa.pdf(:invoice)
    end

    serve([ [ 502, "application/json", "{}" ], [ 503, "application/json", "{}" ] ]) do |url, _|
      Stampa::Client.config.url = url
      assert_raises(Stampa::Client::Unavailable) { Stampa.pdf(:invoice) }
    end
  end

  def test_unreachable_server_is_unavailable
    Stampa::Client.configure { |c| c.url = "http://127.0.0.1:1"; c.retries = 0 }
    assert_raises(Stampa::Client::Unavailable) { Stampa.pdf(:invoice) }
  end

  def test_missing_configuration_fails_clearly
    Stampa::Client.configure { |c| c.url = nil }
    assert_raises(Stampa::Client::Error) { Stampa.pdf(:invoice) }
  end

  def test_json_with_accents_and_symbols_parses
    body = %([{"key":"fattura","sample_data":{"totale":"€ 1.290,00","città":"Forlì"}}])
    serve([ [ 200, "application/json; charset=utf-8", body ] ]) do |url, _|
      Stampa::Client.config.url = url
      assert_equal "€ 1.290,00", Stampa.templates.first["sample_data"]["totale"]
    end
  end

  def test_render_later_posts_the_webhook_and_metadata
    serve([ [ 202, "application/json", %({"id":12,"status":"pending"}) ] ]) do |url, requests|
      Stampa::Client.config.url = url
      result = Stampa.render_later(:invoice, { number: "42" }, webhook_url: "https://app.test/hooks", metadata: { invoice_id: 42 })

      assert_equal({ "id" => 12, "status" => "pending" }, result)
      request = requests.pop
      assert_match %r{\APOST /v1/renders HTTP/1.1}, request
      assert_equal({ "template" => "invoice", "data" => { "number" => "42" }, "webhook_url" => "https://app.test/hooks",
                     "metadata" => { "invoice_id" => 42 } }, JSON.parse(request.split("\r\n\r\n", 2).last))
    end
  end

  def test_templates_lists_json
    serve([ [ 200, "application/json", %([{"key":"invoice","live_version":2}]) ] ]) do |url, requests|
      Stampa::Client.config.url = url
      assert_equal [ { "key" => "invoice", "live_version" => 2 } ], Stampa.templates
      assert_match %r{\AGET /v1/templates HTTP/1.1}, requests.pop
    end
  end

  private
    # Answers each connection with the next canned response.
    def serve(responses)
      server = TCPServer.new("127.0.0.1", 0)
      requests = Queue.new
      thread = Thread.new do
        responses.each do |status, type, body|
          socket = server.accept
          head = +""
          head << socket.readline until head.end_with?("\r\n\r\n")
          length = head[/Content-Length: (\d+)/i, 1].to_i
          requests << (head + socket.read(length).to_s)
          socket.write("HTTP/1.1 #{status} X\r\nContent-Type: #{type}\r\nContent-Length: #{body.bytesize}\r\nConnection: close\r\n\r\n#{body}")
          socket.close
        end
      end
      yield "http://127.0.0.1:#{server.addr[1]}", requests
    ensure
      thread&.join(2)
      server&.close
    end
end
