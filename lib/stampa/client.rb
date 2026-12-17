require "json"
require "net/http"
require "uri"
require "openssl"
require "stringio"
require "stampa/client/version"

module Stampa
  # Talks to a Stampa server.
  #
  #   Stampa::Client.configure do |config|
  #     config.api_key = ENV["STAMPA_API_KEY"]   # the hosted Stampa; set config.url for your own
  #   end
  #
  #   pdf = Stampa.pdf(:invoice, { number: "2026-42", customer: { name: "Rossi" } })
  #   invoice.pdf.attach(io: StringIO.new(pdf), filename: "fattura-2026-42.pdf", content_type: "application/pdf")
  module Client
    class Error < StandardError
      attr_reader :status, :code

      def initialize(message, status: nil, code: nil)
        super(message)
        @status = status
        @code = code
      end
    end

    # The API key is missing, wrong or revoked.
    class Unauthorized < Error; end
    # No such template in the key's project, or no published version.
    class NotFound < Error; end
    # The template failed to render with this data (Liquid error, unsafe content).
    class TemplateError < Error; end
    # The server or its PDF engine is unreachable or failing. Worth retrying later.
    class Unavailable < Error; end

    # The hosted Stampa. Point config.url (or STAMPA_URL) elsewhere to use your own server.
    DEFAULT_URL = "https://stampa.campoli.me"

    class Configuration
      attr_accessor :url, :api_key, :webhook_secret, :open_timeout, :read_timeout, :retries

      def initialize
        @url = ENV.fetch("STAMPA_URL", DEFAULT_URL)
        @api_key = ENV["STAMPA_API_KEY"]
        @webhook_secret = ENV["STAMPA_WEBHOOK_SECRET"]
        @open_timeout = 5
        @read_timeout = 60
        @retries = 2
      end
    end

    class << self
      def config = (@config ||= Configuration.new)

      def configure
        yield config
      end

      def reset! = (@config = nil)

      # PDF bytes for a template rendered with data. `version:` pins a template version;
      # `store: true` asks Stampa to keep a copy (by default it passes the PDF through).
      def pdf(key, data = {}, version: nil, filename: nil, store: nil)
        body = { template: key.to_s, data:, version:, filename:, store: }.compact
        request(Net::HTTP::Post, "/v1/render", body).body.b
      end

      # Asks Stampa to render in the background and POST the PDF to webhook_url.
      # `metadata` comes back with the webhook, so you know which record it's for.
      # Returns the render's status: { "id" => 12, "status" => "pending", ... }
      def render_later(key, data = {}, webhook_url:, metadata: {}, version: nil, filename: nil, store: nil)
        body = { template: key.to_s, data:, webhook_url:, metadata:, version:, filename:, store: }.compact
        parse_json(request(Net::HTTP::Post, "/v1/renders", body).body)
      end

      # Where an async render stands: status, delivery attempts, errors.
      def render_status(id)
        parse_json(request(Net::HTTP::Get, "/v1/renders/#{Integer(id)}").body)
      end

      # The templates this key's project can render, with their sample data.
      def templates
        parse_json(request(Net::HTTP::Get, "/v1/templates").body)
      end

      private
        def request(verb, path, body = nil)
          attempts = 0
          begin
            attempts += 1
            perform(verb, path, body)
          rescue Unavailable
            raise if attempts > config.retries

            sleep(0.5 * attempts)
            retry
          end
        end

        def perform(verb, path, body)
          raise Error, "Stampa::Client.config.url is not set" if config.url.to_s.empty?
          raise Unauthorized, "Stampa::Client.config.api_key is not set" if config.api_key.to_s.empty?

          uri = URI.join(config.url.to_s.chomp("/") + "/", path.delete_prefix("/"))
          request = verb.new(uri)
          request["Authorization"] = "Bearer #{config.api_key}"
          request["Accept"] = "application/pdf, application/json"
          if body
            request["Content-Type"] = "application/json"
            request.body = JSON.generate(body)
          end

          response = Net::HTTP.start(uri.host, uri.port, use_ssl: uri.scheme == "https",
                                     open_timeout: config.open_timeout, read_timeout: config.read_timeout) do |http|
            http.request(request)
          end
          check(response)
        rescue SystemCallError, IOError, Timeout::Error, SocketError, OpenSSL::SSL::SSLError => error
          raise Unavailable, "Stampa unreachable at #{config.url}: #{error.message}"
        end

        # Net::HTTP hands back binary strings; the API always speaks UTF-8 JSON.
        def parse_json(body)
          JSON.parse(body.to_s.dup.force_encoding(Encoding::UTF_8))
        end

        def check(response)
          return response if response.is_a?(Net::HTTPSuccess)

          payload = parse_json(response.body) rescue {}
          message = payload["message"] || "Stampa answered #{response.code}"
          status = response.code.to_i
          klass = case status
          when 401, 403 then Unauthorized
          when 404 then NotFound
          when 422 then TemplateError
          when 500.. then Unavailable
          else Error
          end
          raise klass.new(message, status:, code: payload["error"])
        end
    end
  end

  # Stampa.pdf / Stampa.render_later / Stampa.templates, unless the full engine is loaded here too.
  unless respond_to?(:pdf)
    def self.pdf(...) = Client.pdf(...)
    def self.render_later(...) = Client.render_later(...)
    def self.templates = Client.templates
  end
end

require "stampa/client/webhook"
