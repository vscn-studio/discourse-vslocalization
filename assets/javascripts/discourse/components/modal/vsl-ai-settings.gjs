import Component from "@glimmer/component";
import { tracked } from "@glimmer/tracking";
import { fn } from "@ember/helper";
import { on } from "@ember/modifier";
import { action } from "@ember/object";
import DSegmentedControl from "discourse/components/d-segmented-control";
import { ajax } from "discourse/lib/ajax";
import { extractError } from "discourse/lib/ajax-error";
import { eq, or } from "discourse/truth-helpers";
import DButton from "discourse/ui-kit/d-button";
import DModal from "discourse/ui-kit/d-modal";
import { i18n } from "discourse-i18n";

const endpoints = {
  openai: "https://api.openai.com/v1",
  anthropic: "https://api.anthropic.com/v1",
};

export default class VslAiSettings extends Component {
  @tracked draft = { ...this.args.model.preference, api_key: "" };
  @tracked pending;
  @tracked error;
  @tracked tested = false;

  get modes() {
    return [
      { value: "community", label: i18n("vsl.ai_community") },
      { value: "personal", label: i18n("vsl.ai_personal") },
    ];
  }

  get personal() {
    return this.draft.mode === "personal";
  }

  get anthropic() {
    return this.draft.protocol === "anthropic";
  }

  get hasSavedKey() {
    const saved = this.args.model.preference;
    return (
      saved.has_api_key &&
      saved.endpoint === this.draft.endpoint?.trim().replace(/\/$/, "") &&
      saved.protocol === this.draft.protocol
    );
  }

  update(values) {
    this.draft = { ...this.draft, ...values };
    this.error = null;
    this.tested = false;
  }

  @action
  selectMode(mode) {
    if (this.pending) {
      return;
    }
    this.update({
      mode,
      endpoint: this.draft.endpoint || endpoints[this.draft.protocol],
    });
  }

  @action
  change(field, event) {
    const value = event.target.value;
    if (
      field === "protocol" &&
      this.draft.endpoint === endpoints[this.draft.protocol]
    ) {
      this.update({ protocol: value, endpoint: endpoints[value] });
    } else {
      this.update({ [field]: value });
    }
  }

  @action
  async submit(event) {
    event.preventDefault();
    if (this.pending) {
      return;
    }
    const testing = event.submitter?.value === "test";
    this.pending = testing ? "test" : "save";
    this.tested = false;
    this.error = null;
    const { mode, protocol, endpoint, model_id, api_key, prompt, glossary } =
      this.draft;
    const data = {
      preference: this.personal
        ? { mode, protocol, endpoint, model_id, api_key, prompt, glossary }
        : { mode },
    };
    try {
      if (testing) {
        await ajax("/l10n/ai-settings/test.json", { type: "POST", data });
        this.tested = true;
      } else {
        await ajax("/l10n/ai-settings.json", { type: "PUT", data });
        await this.args.model.refresh();
        if (!this.isDestroying && !this.isDestroyed) {
          this.args.closeModal();
        }
      }
    } catch (error) {
      this.error = extractError(error);
    } finally {
      this.pending = null;
    }
  }

  <template>
    <DModal @title={{i18n "vsl.ai_settings"}} @closeModal={{@closeModal}}>
      <:body>
        <form id="vsl-ai-settings-form" {{on "submit" this.submit}}>
          <DSegmentedControl
            @name="vsl-ai-mode"
            @label="vsl.ai_settings"
            @items={{this.modes}}
            @value={{this.draft.mode}}
            @onSelect={{this.selectMode}}
            disabled={{this.pending}}
          />
          {{#unless @model.site_enabled}}
            <p class="vsl-notice" role="status">{{i18n
                "vsl.ai_site_disabled"
              }}</p>
          {{/unless}}
          {{#if this.personal}}
            <fieldset class="vsl-form vsl-ai-fields" disabled={{this.pending}}>
              <label><span>{{i18n "vsl.ai_protocol"}}</span>
                <select
                  name="protocol"
                  {{on "change" (fn this.change "protocol")}}
                >
                  <option
                    value="openai"
                    selected={{unless this.anthropic true}}
                  >{{i18n "vsl.ai_openai"}}</option>
                  <option
                    value="anthropic"
                    selected={{this.anthropic}}
                  >Anthropic Messages</option>
                </select>
              </label>
              <label><span>{{i18n "vsl.ai_endpoint"}}</span>
                <input
                  name="endpoint"
                  type="url"
                  value={{this.draft.endpoint}}
                  maxlength="2048"
                  required
                  spellcheck="false"
                  {{on "input" (fn this.change "endpoint")}}
                />
              </label>
              <label><span>{{i18n "vsl.ai_model"}}</span>
                <input
                  name="model_id"
                  value={{this.draft.model_id}}
                  maxlength="200"
                  required
                  spellcheck="false"
                  {{on "input" (fn this.change "model_id")}}
                />
              </label>
              <label><span>{{i18n "vsl.ai_key"}}</span>
                <input
                  name="api_key"
                  type="password"
                  value={{this.draft.api_key}}
                  placeholder={{if this.hasSavedKey (i18n "vsl.ai_key_saved")}}
                  required={{unless this.hasSavedKey true}}
                  maxlength="8192"
                  autocomplete="new-password"
                  {{on "input" (fn this.change "api_key")}}
                />
              </label>
              <label><span>{{i18n "vsl.ai_prompt"}}</span>
                <textarea
                  name="prompt"
                  rows="2"
                  value={{this.draft.prompt}}
                  maxlength="65535"
                  {{on "input" (fn this.change "prompt")}}
                ></textarea>
              </label>
              <label><span>{{i18n "vsl.ai_glossary"}}</span>
                <textarea
                  name="glossary"
                  rows="3"
                  value={{this.draft.glossary}}
                  maxlength="65535"
                  {{on "input" (fn this.change "glossary")}}
                ></textarea>
              </label>
            </fieldset>
          {{else if @model.site_enabled}}
            <p class="vsl-muted">{{i18n
                (if
                  @model.community_available
                  "vsl.ai_community_ready"
                  "vsl.ai_community_missing"
                )
              }}</p>
          {{/if}}
          {{#if this.error}}<p
              class="vsl-error"
              role="alert"
            >{{this.error}}</p>{{/if}}
          {{#if this.tested}}<p role="status">{{i18n
                "vsl.ai_test_ok"
              }}</p>{{/if}}
        </form>
      </:body>
      <:footer>
        <DButton
          class="btn-primary"
          @form="vsl-ai-settings-form"
          @type="submit"
          @icon="floppy-disk"
          @label="vsl.ai_save"
          @isLoading={{eq this.pending "save"}}
          @disabled={{this.pending}}
        />
        <DButton
          @form="vsl-ai-settings-form"
          @type="submit"
          value="test"
          @label="vsl.ai_test"
          @isLoading={{eq this.pending "test"}}
          @disabled={{or this.pending (unless @model.site_enabled true)}}
        />
      </:footer>
    </DModal>
  </template>
}
