module Stampa
  module Client
    # Reads a webhook Stampa sent, after checking its signature.
    #
    #   class StampaWebhooksController < ActionController::API
    #     def create
    #       delivery = Stampa::Client::Webhook.from_request(request)
    #       invoice = Invoice.find(delivery.metadata["invoice_id"])
    #       if delivery.succeeded?
    #         invoice.pdf.attach(delivery.attachable)
    #       else
    #         Rails.logger.error("Stampa render #{delivery.render_id} failed: #{delivery.error}")
    #       end
    #       head :ok
    #     rescue Stampa::Client::Webhook::InvalidSignature
    #       head :unauthorized
    #     end
    #   end
    module Webhook
      class InvalidSignature < Client::Error; end

      # Signatures older than this are refused, so a captured request can't be replayed later.
      TOLERANCE = 5 * 60

      Delivery = Struct.new(:event, :render_id, :template, :version, :filename, :metadata, :pdf, :error, keyword_init: true) do
        def succeeded? = event == "render.succeeded"
        def failed? = event == "render.failed"

        # What Active Storage's attach takes: `invoice.pdf.attach(delivery.attachable)`.
        def attachable
          raise Client::Error, "render #{render_id} failed, there's no PDF: #{error}" unless succeeded?

          { io: StringIO.new(pdf), filename:, content_type: "application/pdf" }
        end
      end

      class << self
        # From a Rails or Rack request.
        def from_request(request, secret: Client.config.webhook_secret)
          body = request.body.read
          request.body.rewind if request.body.respond_to?(:rewind)
          header = ->(name) { request.get_header("HTTP_#{name.upcase.tr('-', '_')}") }
          parse(body:, headers: header, secret:)
        end

        # `headers` is a Hash (any case) or anything responding to #call(name).
        def parse(body:, headers:, secret: Client.config.webhook_secret, now: Time.now)
          read = headers.respond_to?(:call) ? headers : ->(name) { headers.find { |k, _| k.to_s.casecmp?(name) }&.last }
          verify!(body:, signature: read.("X-Stampa-Signature"), secret:, now:)

          event = read.("X-Stampa-Event")
          if event == "render.failed"
            payload = JSON.parse(body.to_s.dup.force_encoding(Encoding::UTF_8))
            Delivery.new(event:, render_id: payload["id"], template: payload["template"], metadata: payload["metadata"] || {},
                         error: payload["error"])
          else
            Delivery.new(event:, render_id: read.("X-Stampa-Render-Id").to_i, template: read.("X-Stampa-Template"),
                         version: read.("X-Stampa-Template-Version").to_i, filename: read.("X-Stampa-Filename"),
                         metadata: decode_metadata(read.("X-Stampa-Metadata")), pdf: body.to_s.b)
          end
        end

        def verify!(body:, signature:, secret:, now: Time.now)
          raise InvalidSignature, "no webhook secret configured" if secret.to_s.empty?

          timestamp, given = signature.to_s.scan(/t=(\d+),v1=(\h+)/).first
          raise InvalidSignature, "missing or malformed X-Stampa-Signature" unless timestamp && given
          raise InvalidSignature, "signature too old" if (now.to_i - timestamp.to_i).abs > TOLERANCE

          expected = OpenSSL::HMAC.hexdigest("SHA256", secret, "#{timestamp}.#{body}")
          raise InvalidSignature, "signature doesn't match" unless secure_compare(expected, given)

          true
        end

        private
          def decode_metadata(value)
            return {} if value.to_s.empty?

            JSON.parse(value.unpack1("m0").force_encoding(Encoding::UTF_8)) # strict Base64, no gem needed
          end

          def secure_compare(a, b)
            return false unless a.bytesize == b.bytesize

            OpenSSL.fixed_length_secure_compare(a, b)
          end
      end
    end
  end
end
