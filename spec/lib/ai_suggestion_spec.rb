# frozen_string_literal: true

require "rails_helper"

RSpec.describe DiscourseVsLocalization::AiSuggestion do
  let(:user) { Fabricate(:user) }
  let(:project) do
    DiscourseVsLocalization::Project.create!(mod_id: "demo", source_language: "en", target_language: "zh-cn")
  end
  let(:editor) { DiscourseVsLocalization::Editor.new(project, user) }
  let(:entry) { editor.create!(key: "lamp", source: "Lamp {0}", target: "") }
  let(:llm) { instance_double(DiscourseAi::Completions::Llm) }

  before do
    skip "Requires the optional discourse-ai plugin" unless defined?(DiscourseAi::Completions::Llm)
    allow(Jobs).to receive(:enqueue).with(:vsl_fetch_mod_metadata, any_args)
    allow(SiteSetting).to receive_messages(
      vslocalization_ai_enabled: true,
      discourse_ai_enabled: true,
      ai_default_llm_model: "42",
      vslocalization_ai_prompt: "Keep placeholders",
      vslocalization_ai_glossary: "Lamp = 灯"
    )
    allow(DiscourseAi::Completions::Llm).to receive(:proxy).with("42").and_return(llm)
  end

  it "passes the language pair, glossary and current draft to Discourse AI without creating a revision" do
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

  it "requests ID-matched translations from the community model with legacy single-entry guidance" do
    SiteSetting.vslocalization_community_ai_bulk_enabled = true
    SiteSetting.vslocalization_community_ai_suggestions_enabled = false
    allow(SiteSetting).to receive(:vslocalization_ai_prompt).and_return("只返回译文正文")
    stone = editor.create!(key: "stone", source: "Stone", target: "")
    expect(llm).to receive(:generate).once do |prompt, user:, feature_name:|
      expect(feature_name).to eq("vs_localization")
      expect(user).to eq(self.user)
      expect(prompt.system_message_text).to match(/只返回译文正文.*Return a JSON array/m)
      expect(prompt.system_message_text).to include("en to zh-cn", "Lamp = 灯")
      expect(JSON.parse(prompt.messages.last[:content])).to eq(
        "mod" => project.mod_id, "entries" => [entry, stone].map { |item| item.slice(:id, :key, :source) }
      )
      rows = [{ id: stone.id, translation: "石头" }, { id: entry.id, translation: "灯 {0}" }]
      "```json\n#{rows.to_json}\n```"
    end
    expect(described_class.generate_batch(project, [entry, stone], user)).to eq(
      entry.id => "灯 {0}", stone.id => "石头"
    )
  end
end
