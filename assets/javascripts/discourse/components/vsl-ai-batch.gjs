import Component from "@glimmer/component";
import { tracked } from "@glimmer/tracking";
import { action } from "@ember/object";
import didInsert from "@ember/render-modifiers/modifiers/did-insert";
import didUpdate from "@ember/render-modifiers/modifiers/did-update";
import { cancel, later } from "@ember/runloop";
import { ajax } from "discourse/lib/ajax";
import { extractError } from "discourse/lib/ajax-error";
import DButton from "discourse/ui-kit/d-button";
import { i18n } from "discourse-i18n";

export default class VslAiBatch extends Component {
  @tracked localBatch;
  @tracked starting = false;
  @tracked error;
  timer;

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
    return i18n("vsl.ai_batch_" + this.batch.state, {
      ...this.batch,
      done: this.processed,
    });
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
    try {
      const { batch } = await ajax(this.url);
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
          this.localBatch = null;
        }
      }
    } finally {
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
          @label="vsl.ai_translate_all"
          @title={{if @enabled "vsl.ai_batch_hint" "vsl.ai_disabled"}}
          @disabled={{this.disabled}}
          @isLoading={{this.starting}}
          @action={{this.start}}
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
        </div>
      {{/if}}
      {{#if this.error}}<span
          class="vsl-error"
          role="alert"
        >{{this.error}}</span>{{/if}}
    </div>
  </template>
}
