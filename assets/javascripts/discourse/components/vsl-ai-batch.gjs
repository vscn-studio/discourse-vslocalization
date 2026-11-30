import Component from "@glimmer/component";
import { tracked } from "@glimmer/tracking";
import { fn } from "@ember/helper";
import { action } from "@ember/object";
import didInsert from "@ember/render-modifiers/modifiers/did-insert";
import didUpdate from "@ember/render-modifiers/modifiers/did-update";
import { cancel, later } from "@ember/runloop";
import { service } from "@ember/service";
import { ajax } from "discourse/lib/ajax";
import { extractError } from "discourse/lib/ajax-error";
import { eq } from "discourse/truth-helpers";
import DButton from "discourse/ui-kit/d-button";
import { i18n } from "discourse-i18n";
import VslAiSettings from "./modal/vsl-ai-settings";

export default class VslAiBatch extends Component {
  @service modal;

  @tracked localBatch;
  @tracked pending;
  @tracked loadingSettings = false;
  @tracked error;
  timer;
  polling = false;
  pollVersion = 0;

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
      this.pending ||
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
    if (this.batch?.state === "cancelled") {
      return "vsl.ai_continue";
    }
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
  async changeBatch(stop) {
    if (this.pending || (stop ? !this.batch?.can_stop : this.disabled)) {
      return;
    }
    this.pollVersion++;
    cancel(this.timer);
    this.pending = stop ? "stop" : "start";
    this.error = null;
    try {
      const { batch } = stop
        ? await ajax("/l10n/" + this.args.project.id + "/ai-batch/stop.json", {
            type: "POST",
            data: { batch_id: this.batch.id },
          })
        : await ajax(this.url, { type: "POST" });
      if (!this.isDestroying && !this.isDestroyed) {
        this.localBatch = batch;
        if (!this.running) {
          await this.args.refresh();
        }
      }
    } catch (error) {
      if (!this.isDestroying && !this.isDestroyed) {
        this.error = extractError(error);
      }
    } finally {
      this.pending = null;
      this.watch();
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
    if (
      this.running &&
      !this.pending &&
      !this.isDestroying &&
      !this.isDestroyed
    ) {
      this.timer = later(this, this.poll, this.error ? 8000 : 2000);
    }
  }

  async poll() {
    if (this.polling) {
      return;
    }
    this.polling = true;
    const version = this.pollVersion;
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
      if (
        version !== this.pollVersion ||
        this.isDestroying ||
        this.isDestroyed
      ) {
        return;
      }
      this.error = null;
      this.localBatch = batch;
      if (!this.running) {
        await this.args.refresh();
      }
    } catch (error) {
      if (
        version === this.pollVersion &&
        !this.isDestroying &&
        !this.isDestroyed
      ) {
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
          class="btn-default"
          @icon="wand-magic-sparkles"
          @label={{this.startLabel}}
          @translatedTitle={{if
            @enabled
            (i18n "vsl.ai_batch_hint")
            @disabledReason
          }}
          @disabled={{this.disabled}}
          @isLoading={{eq this.pending "start"}}
          @action={{fn this.changeBatch false}}
        />
        {{#if this.batch.can_stop}}
          <DButton
            class="btn-danger"
            @icon="stop"
            @label="vsl.ai_stop"
            @disabled={{this.pending}}
            @isLoading={{eq this.pending "stop"}}
            @action={{fn this.changeBatch true}}
          />
        {{/if}}
        <DButton
          class="btn-default"
          @icon="gear"
          @title="vsl.ai_settings"
          @ariaLabel="vsl.ai_settings"
          @action={{this.settings}}
          @disabled={{this.loadingSettings}}
          @isLoading={{this.loadingSettings}}
        />
        {{#unless this.running}}
          {{#if @disabledReason}}<span
              class="vsl-muted"
            >{{@disabledReason}}</span>{{/if}}
        {{/unless}}
      {{/if}}
      {{#if this.batch}}
        <div class="vsl-batch-status" role="status">
          {{#if this.batch.total}}
            <progress
              class="vsl-progress-bar"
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
