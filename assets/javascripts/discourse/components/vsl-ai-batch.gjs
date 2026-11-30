import Component from "@glimmer/component";
import { tracked } from "@glimmer/tracking";
import { action } from "@ember/object";
import didInsert from "@ember/render-modifiers/modifiers/did-insert";
import didUpdate from "@ember/render-modifiers/modifiers/did-update";
import { cancel, later } from "@ember/runloop";
import { service } from "@ember/service";
import { ajax } from "discourse/lib/ajax";
import { extractError } from "discourse/lib/ajax-error";
import DButton from "discourse/ui-kit/d-button";
import { i18n } from "discourse-i18n";
import VslAiSettings from "./modal/vsl-ai-settings";

export default class VslAiBatch extends Component {
  @service modal;

  @tracked localBatch;
  @tracked starting = false;
  @tracked loadingSettings = false;
  @tracked error;
  timer;
  polling = false;

  willDestroy() {
    super.willDestroy(...arguments);
    cancel(this.timer);
  }

  get batch() {
    return this.localBatch === undefined ? this.args.initial : this.localBatch;
  }

  get url() {
    return "/l10n/" + this.args.project.id + "/ai-batch.json";
  }

  get running() {
    return this.batch?.state === "running";
  }

  get disabled() {
    return (
      !this.args.enabled ||
      this.starting ||
      this.running ||
      this.args.project.total <= this.args.project.translated
    );
  }

  get processed() {
    return this.batch.translated + this.batch.skipped + this.batch.failed;
  }

  get summary() {
    return i18n("vsl.ai_batch_" + this.batch.phase, {
      ...this.batch,
      done: this.processed,
    });
  }

  get startLabel() {
    return this.batch?.state === "stopped" ||
      (this.batch?.state === "completed" && this.batch.failed > 0)
      ? "vsl.ai_retry"
      : "vsl.ai_translate_all";
  }

  @action
  async settings() {
    this.loadingSettings = true;
    this.error = null;
    try {
      const model = await ajax("/l10n/ai-settings.json");
      if (!this.isDestroying && !this.isDestroyed) {
        this.modal.show(VslAiSettings, {
          model: { ...model, refresh: this.args.refresh },
        });
      }
    } catch (error) {
      this.error = extractError(error);
    } finally {
      this.loadingSettings = false;
    }
  }

  @action
  async start() {
    if (this.disabled) {
      return;
    }
    this.starting = true;
    this.error = null;
    try {
      const { batch } = await ajax(this.url, { type: "POST" });
      if (!this.isDestroying && !this.isDestroyed) {
        this.localBatch = batch;
        if (this.running) {
          this.watch();
        } else {
          await this.args.refresh();
        }
      }
    } catch (error) {
      if (!this.isDestroying && !this.isDestroyed) {
        this.error = extractError(error);
      }
    } finally {
      this.starting = false;
    }
  }

  @action
  sync() {
    this.localBatch = undefined;
    this.watch();
  }

  @action
  watch() {
    cancel(this.timer);
    if (this.running && !this.isDestroying && !this.isDestroyed) {
      this.timer = later(this, this.poll, this.error ? 8000 : 2000);
    }
  }

  async poll() {
    if (this.polling) {
      return;
    }
    this.polling = true;
    const recovering = this.args.canEdit && this.batch?.can_recover;
    try {
      const { batch } = recovering
        ? await ajax(
            "/l10n/" + this.args.project.id + "/ai-batch/recover.json",
            {
              type: "POST",
              data: { batch_id: this.batch.id },
            }
          )
        : await ajax(this.url);
      if (this.isDestroying || this.isDestroyed) {
        return;
      }
      this.error = null;
      this.localBatch = batch;
      if (!this.running) {
        await this.args.refresh();
      }
    } catch (error) {
      if (!this.isDestroying && !this.isDestroyed) {
        this.error = extractError(error);
        if ([403, 404].includes(error.jqXHR?.status)) {
          // The project may have a newer batch. Read its public status on the next poll.
          this.localBatch = recovering
            ? { ...this.batch, can_recover: false }
            : null;
        }
      }
    } finally {
      this.polling = false;
      this.watch();
    }
  }

  <template>
    <div
      class="vsl-ai-controls"
      {{didInsert this.watch}}
      {{didUpdate this.sync @initial}}
    >
      {{#if @canEdit}}
        <DButton
          @icon="wand-magic-sparkles"
          @label={{this.startLabel}}
          @title={{if @enabled "vsl.ai_batch_hint" "vsl.ai_disabled"}}
          @disabled={{this.disabled}}
          @isLoading={{this.starting}}
          @action={{this.start}}
        />
        <DButton
          @icon="gear"
          @title="vsl.ai_settings"
          @ariaLabel="vsl.ai_settings"
          @action={{this.settings}}
          @disabled={{this.loadingSettings}}
          @isLoading={{this.loadingSettings}}
        />
      {{/if}}
      {{#if this.batch}}
        <div class="vsl-batch-status" role="status">
          {{#if this.batch.total}}
            <progress
              max={{this.batch.total}}
              value={{this.processed}}
              aria-label={{i18n "vsl.ai_batch_progress"}}
            ></progress>
          {{/if}}
          <span>{{this.summary}}</span>
          {{#if this.batch.error}}<span
              class="vsl-error"
            >{{this.batch.error}}</span>{{/if}}
        </div>
      {{/if}}
      {{#if this.error}}<span
          class="vsl-error"
          role="alert"
        >{{this.error}}</span>{{/if}}
    </div>
  </template>
}
