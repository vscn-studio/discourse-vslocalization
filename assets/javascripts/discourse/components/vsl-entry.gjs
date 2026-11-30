import Component from "@glimmer/component";
import { tracked } from "@glimmer/tracking";
import { fn } from "@ember/helper";
import { on } from "@ember/modifier";
import { action } from "@ember/object";
import { service } from "@ember/service";
import { ajax } from "discourse/lib/ajax";
import { extractError } from "discourse/lib/ajax-error";
import { or } from "discourse/truth-helpers";
import DButton from "discourse/ui-kit/d-button";
import { i18n } from "discourse-i18n";
import { stateLabel } from "../lib/vsl-format";
import VslHistory from "./modal/vsl-history";

export default class VslEntry extends Component {
  @service modal;

  @tracked error;

  get draft() {
    return this.args.drafts.get(this.args.entry.id);
  }

  set draft(value) {
    if (value) {
      this.args.drafts.set(this.args.entry.id, value);
    } else {
      this.args.drafts.delete(this.args.entry.id);
    }
  }

  get conflict() {
    return this.draft?.conflict;
  }

  get busy() {
    return this.args.bulkBusy || this.args.busyEntries.has(this.args.entry.id);
  }

  get entry() {
    return this.draft?.base ?? this.args.entry;
  }

  get source() {
    return this.draft?.source ?? this.entry.source;
  }

  get target() {
    return this.draft?.target ?? this.entry.target;
  }

  get dirty() {
    return (
      this.source !== this.entry.source || this.target !== this.entry.target
    );
  }

  get cannotSave() {
    return this.busy || this.conflict || !this.dirty;
  }

  get cannotConfirm() {
    return (
      this.busy ||
      this.conflict ||
      !this.target.trim() ||
      (this.entry.confirmed && !this.dirty)
    );
  }

  get cannotSuggest() {
    return (
      !this.args.aiEnabled || this.busy || this.conflict || !this.source.trim()
    );
  }

  get aiTitle() {
    return this.args.aiDisabledReason || i18n("vsl.suggest");
  }

  get url() {
    return "/l10n/" + this.args.project.id + "/entries/" + this.entry.id;
  }

  change(field, value) {
    this.draft = {
      ...this.draft,
      base: this.entry,
      source: this.source,
      target: this.target,
      [field]: value,
    };
  }

  @action
  type(field, event) {
    this.change(field, event.target.value);
  }

  @action
  async save(confirm) {
    this.args.busyEntries.add(this.entry.id);
    this.error = null;
    const submitted = {
      base: this.entry,
      source: this.source,
      target: this.target,
      suggestionId: this.draft?.suggestionId,
    };
    try {
      const result = await ajax(this.url + ".json", {
        type: "PUT",
        data: {
          version: submitted.base.version,
          source: submitted.source,
          target: submitted.target,
          confirm,
          suggestion_id: submitted.suggestionId,
        },
      });
      this.draft = {
        base: result.entry,
        source: result.entry.source,
        target: result.entry.target,
      };
      await this.args.refresh();
      this.draft = null;
    } catch (error) {
      const latest = error.jqXHR?.responseJSON?.entry;
      if (latest) {
        this.draft = { ...submitted, conflict: latest };
      }
      this.error = extractError(error);
    } finally {
      this.args.busyEntries.delete(submitted.base.id);
    }
  }

  @action
  useLatest(keepDraft) {
    const latest = this.conflict;
    this.draft = {
      base: latest,
      suggestionId:
        keepDraft && this.target !== this.entry.target
          ? this.draft?.suggestionId
          : undefined,
      source:
        keepDraft && this.source !== this.entry.source
          ? this.source
          : latest.source,
      target:
        keepDraft && this.target !== this.entry.target
          ? this.target
          : latest.target,
    };
    this.error = null;
  }

  @action
  async suggest() {
    this.args.busyEntries.add(this.entry.id);
    this.error = null;
    const base = this.entry;
    const source = this.source;
    try {
      const { suggestion, suggestion_id } = await ajax(
        this.url + "/suggest.json",
        {
          type: "POST",
          data: { source, target: this.target },
        }
      );
      this.draft = {
        base,
        source,
        target: suggestion,
        suggestionId: suggestion_id,
      };
    } catch (error) {
      this.error = extractError(error);
    } finally {
      this.args.busyEntries.delete(base.id);
    }
  }

  @action
  history() {
    this.modal.show(VslHistory, {
      model: {
        url: this.url,
        key: this.entry.key,
        canRestore: this.args.canEdit && !this.dirty && !this.conflict,
        refresh: this.afterRestore,
      },
    });
  }

  @action
  async afterRestore() {
    await this.args.refresh();
    this.draft = this.error = null;
  }

  <template>
    <article class="vsl-entry">
      <header><strong><code>{{@entry.key}}</code></strong>
        <span
          class="vsl-state {{if this.entry.confirmed 'is-confirmed'}}"
        >{{stateLabel this.entry}}</span>
      </header>
      <div class="vsl-editor">
        <label><span>{{i18n "vsl.source"}} · {{@project.source_language}}</span>
          <textarea
            class="form-kit__control-textarea"
            rows="2"
            maxlength="65535"
            readonly={{or this.busy (unless @canEdit true)}}
            value={{this.source}}
            {{on "input" (fn this.type "source")}}
          ></textarea>
        </label>
        <label><span>{{i18n "vsl.target"}} · {{@project.target_language}}</span>
          <textarea
            class="form-kit__control-textarea"
            rows="2"
            maxlength="65535"
            readonly={{or this.busy (unless @canEdit true)}}
            value={{this.target}}
            {{on "input" (fn this.type "target")}}
          ></textarea>
        </label>
        <div class="vsl-actions">
          {{#if @canEdit}}
            <DButton
              class="btn-default"
              @title="vsl.save"
              @icon="floppy-disk"
              @disabled={{this.cannotSave}}
              @action={{fn this.save false}}
            />
            <DButton
              class="btn-primary"
              @title="vsl.confirm"
              @icon="check"
              @disabled={{this.cannotConfirm}}
              @action={{fn this.save true}}
            />
            <DButton
              class="btn-default"
              @ariaLabel="vsl.suggest"
              @translatedTitle={{this.aiTitle}}
              @icon="wand-magic-sparkles"
              @disabled={{this.cannotSuggest}}
              @action={{this.suggest}}
            />
          {{/if}}
          <DButton
            class="btn-flat"
            @title="vsl.history"
            @icon="clock-rotate-left"
            @disabled={{this.busy}}
            @action={{this.history}}
          />
        </div>
      </div>
      {{#if this.error}}<p
          class="vsl-error"
          role="alert"
        >{{this.error}}</p>{{/if}}
      {{#if this.conflict}}
        <div class="vsl-conflict">
          <strong>{{i18n
              "vsl.latest_version"
              version=this.conflict.version
            }}</strong>
          <p>{{this.conflict.source}}</p><p>{{this.conflict.target}}</p>
          <DButton
            class="btn-default"
            @label="vsl.keep_draft"
            @disabled={{this.busy}}
            @action={{fn this.useLatest true}}
          />
          <DButton
            class="btn-default"
            @label="vsl.use_latest"
            @disabled={{this.busy}}
            @action={{fn this.useLatest false}}
          />
        </div>
      {{/if}}
    </article>
  </template>
}
