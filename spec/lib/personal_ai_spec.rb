# frozen_string_literal: true

require "rails_helper"

RSpec.describe DiscourseVsLocalization::PersonalAi do
  let(:user) { Fabricate(:user) }
  let(:ai) { DiscourseVsLocalization::AiSuggestion }
  let(:settings) do
    {
      mode: "personal",
      protocol: "openai",
      endpoint: "https://example.org/v1",
      model_id: "test",
      api_key: "fixture"
    }
  end
  let(:preference) { DiscourseVsLocalization::AiPreference.for_user(user).apply(settings) }
  let(:http) { Net::HTTP.new("example.org", 443, nil) }
  let(:detector) { FinalDestination::SSRFDetector }

  before do
    SiteSetting.vslocalization_ai_enabled = true
    allow(detector).to receive(:lookup_and_filter_ips).with("example.org").and_return(["1.2.3.4"])
    allow(detector).to receive(:ip_allowed?).with("1.2.3.4").and_return(true)
    allow(FinalDestination::HTTP).to receive(:new).with("example.org", 443, nil).and_return(http)
    allow(http).to receive(:start).and_yield
  end

  def reply(status, body)
    response = instance_double(Net::HTTPResponse, code: status.to_s)
    allow(response).to receive(:read_body).and_yield(body)
    allow(http).to receive(:request) do |request, &block|
      yield request if block_given?
      block.call(response)
    end
  end

  it "sends the selected OpenAI model to the pinned HTTPS endpoint" do
    reply(200, { choices: [{ message: { content: "OK" } }] }.to_json) do |request|
      expect(http.ipaddr).to eq("1.2.3.4")
      expect(http.use_ssl?).to be(true)
      expect(http.verify_mode).to eq(OpenSSL::SSL::VERIFY_PEER)
      expect(request.path).to eq("/v1/chat/completions")
      expect(request["Authorization"]).to eq("Bearer fixture")
      expect(JSON.parse(request.body)).to include(
        "model" => "test",
        "messages" => [
          { "role" => "system", "content" => "instructions" },
          { "role" => "user", "content" => "text" }
        ]
      )
    end
    expect(described_class.complete(preference, "instructions", "text")).to eq("OK")
  end

  it "supports a full Anthropic Messages endpoint and reads only text blocks" do
    preference.apply(
      settings.merge(protocol: "anthropic", endpoint: "https://example.org/v1/messages")
    )
    reply(
      200,
      { content: [{ type: "thinking", thinking: "..." }, { type: "text", text: "OK" }] }.to_json
    ) do |request|
      expect(request.path).to eq("/v1/messages")
      expect(request["x-api-key"]).to eq("fixture")
      expect(request["Authorization"]).to be_nil
      expect(JSON.parse(request.body)).to include(
        "system" => "instructions",
        "messages" => [{ "role" => "user", "content" => "text" }]
      )
    end
    expect(described_class.complete(preference, "instructions", "text")).to eq("OK")
  end

  it "returns actionable errors without exposing response bodies or following redirects" do
    {
      302 => "endpoint",
      401 => "credentials",
      429 => "rate_limit",
      504 => "timeout",
      500 => "provider"
    }.each do |status, code|
      reply(status, "sensitive provider response")
      expect { ai.test!(user, preference) }.to raise_error(ai::Unavailable) do |error|
        expect(error.code).to eq(code)
        expect(error.message).not_to include("sensitive")
      end
    end
    [
      "invalid JSON",
      "[]",
      '{"choices":{}}',
      '{"choices":[{"message":{"content":{}}}]}'
    ].each do |body|
      reply(200, body)
      expect { ai.test!(user, preference) }.to raise_error(ai::Unavailable) { |error|
        expect(error.code).to eq("response")
      }
    end
  end

  it "rejects non-public resolved addresses before sending the credential" do
    allow(detector).to receive(:lookup_and_filter_ips).and_return(["127.0.0.1"])
    allow(detector).to receive(:ip_allowed?).with("127.0.0.1").and_return(false)
    expect(http).not_to receive(:start)
    expect { ai.test!(user, preference) }.to raise_error(ai::Unavailable) { |error|
      expect(error.code).to eq("endpoint")
    }
  end
end
