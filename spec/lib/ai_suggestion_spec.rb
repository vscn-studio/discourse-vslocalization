# frozen_string_literal: true

require "rails_helper"

RSpec.describe DiscourseVsLocalization::AiSuggestion do
  it "passes the language pair, glossary and current draft to Discourse AI without creating a revision" do
    skip "Requires the optional discourse-ai plugin" unless defined?(DiscourseAi::Completions::Llm)
    user = Fabricate(:user)
    allow(Jobs).to receive(:enqueue).with(:vsl_fetch_mod_metadata, any_args)
    project =
      DiscourseVsLocalization::Project.create!(
        mod_id: "demo",
        source_language: "en",
        target_language: "zh-cn"
      )
    entry =
      DiscourseVsLocalization::Editor.new(project, user).create!(
        key: "lamp",
        source: "Lamp {0}",
        target: ""
      )
    allow(SiteSetting).to receive_messages(
      vslocalization_ai_enabled: true,
      discourse_ai_enabled: true,
      ai_default_llm_model: "42",
      vslocalization_ai_prompt: "Keep placeholders",
      vslocalization_ai_glossary: "Lamp = 灯"
    )
    llm = instance_double(DiscourseAi::Completions::Llm)
    allow(DiscourseAi::Completions::Llm).to receive(:proxy).with("42").and_return(llm)
    expect(llm).to receive(:generate) do |prompt, user:, feature_name:|
      expect(user).to be_a(User)
      expect(feature_name).to eq("vs_localization")
      expect(prompt.system_message_text).to include("en to zh-cn", "Lamp = 灯", "Keep placeholders")
      expect(JSON.parse(prompt.messages.last[:content])).to include(
        "key" => "demo:lamp",
        "current_translation" => "台灯 {0}"
      )
      "灯 {0}"
    end
    expect(described_class.generate(project, entry, entry.source, "台灯 {0}", user)).to eq("灯 {0}")
    expect(entry.reload.target).to eq("")
    expect(entry.revisions.count).to eq(1)
  end
end
