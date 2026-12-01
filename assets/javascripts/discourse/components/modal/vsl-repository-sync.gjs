import Component from "@glimmer/component";
import { tracked } from "@glimmer/tracking";
import { fn } from "@ember/helper";
import { on } from "@ember/modifier";
import { action } from "@ember/object";
import { schedule } from "@ember/runloop";
import didInsert from "@ember/render-modifiers/modifiers/did-insert";
import { ajax } from "discourse/lib/ajax";
import { extractError } from "discourse/lib/ajax-error";
import DButton from "discourse/ui-kit/d-button";
import DModal from "discourse/ui-kit/d-modal";
import { i18n } from "discourse-i18n";
import VslPagination from "../vsl-pagination";

function fieldLabel(field) {
  return i18n("vsl." + field);
}

export default class VslRepositorySync extends Component {
  @tracked data;
  @tracked directory = "";
  @tracked version = "";
  @tracked busy = false;
  @tracked error;

  get url() {
    return "/l10n/" + this.args.model.project.id + "/repository-sync";
  }

  get baseGame() {
    return this.args.model.project.mod_id === "game";
  }

  get lastRead() {
    return this.data?.last_read_at && new Date(this.data.last_read_at).toLocaleString();
  }

  get commitUrl() {
    return "https://github.com/vscn-studio/VintageStory-Chinese-Language-Package/commit/" + this.data.last_push_commit;
  }

  @action
  open() {
    schedule("afterRender", this, this.load, 1);
  }

  @action
  edit(field, event) {
    this[field] = event.target.value;
  }

  @action
  async load(page = 1) {
    this.busy = true;
    this.error = null;
    try {
      this.data = await ajax(this.url + ".json", { data: { page } });
      this.directory = this.data.directory;
      this.version = this.data.version || "";
    } catch (error) {
      this.error = extractError(error);
    } finally {
      this.busy = false;
    }
  }

  async change(url, type, data) {
    if (this.busy) {
      return;
    }
    this.busy = true;
    this.error = null;
    try {
      await ajax(url + ".json", { type, data });
      await this.load(this.data.page);
      await this.args.model.refresh();
    } catch (error) {
      const message = extractError(error);
      if (error.jqXHR?.status === 409) {
        await this.load(this.data.page);
      }
      this.error = message;
    } finally {
      this.busy = false;
    }
  }

  @action
  bind(event) {
    event.preventDefault();
    return this.change(this.url, "PUT", { directory: this.directory.trim(), version: this.version.trim() });
  }

  @action
  unbind() {
    return this.change(this.url, "DELETE");
  }

  @action
  resolve(row, choice) {
    return this.change(this.url + "/resolve", "POST", { key: row.key, field: row.field, token: row.token, choice });
  }

  <template>
    <DModal @title={{i18n "vsl.sync.title"}} @closeModal={{@closeModal}}>
      <:body>
        <div class="vsl-form vsl-repository-sync" {{didInsert this.open}}>
          {{#if this.error}}<p class="vsl-error" role="alert">{{this.error}}</p>{{/if}}
          {{#if this.data}}
            {{#if this.data.error}}<p class="vsl-error" role="alert">{{this.data.error}}</p>{{/if}}
            {{#if this.data.bound}}
              <code>{{this.data.path}}</code>
              <p>{{i18n "vsl.sync.schedule" hour=this.data.hour}}</p>
              {{#if this.data.missing}}<p role="status">{{i18n "vsl.sync.missing"}}</p>{{/if}}
              {{#if this.lastRead}}<p>{{i18n "vsl.sync.last_read" time=this.lastRead}}</p>{{/if}}
              {{#if this.data.last_push_commit}}
                <a href={{this.commitUrl}} target="_blank" rel="noopener noreferrer">{{i18n "vsl.sync.last_push"}}</a>
              {{/if}}
            {{else}}
              <p>{{i18n "vsl.sync.unbound"}}</p>
            {{/if}}
            {{#if this.data.can_configure}}
              <form class="vsl-form" {{on "submit" this.bind}}>
                {{#unless this.baseGame}}
                  <label><span>{{i18n "vsl.pr.directory"}}</span><input
                      class="form-kit__control-input" required maxlength="100" value={{this.directory}}
                      {{on "input" (fn this.edit "directory")}}
                    /></label>
                {{/unless}}
                <label><span>{{i18n (if this.baseGame "vsl.pr.game_version" "vsl.pr.version")}}</span><input
                    class="form-kit__control-input" required maxlength="100" value={{this.version}} readonly={{@model.project.version}}
                    {{on "input" (fn this.edit "version")}}
                  /></label>
                <div class="vsl-actions">
                  <DButton class="btn-primary" @type="submit" @icon="check" @label="vsl.sync.bind" @disabled={{this.busy}} />
                  {{#if this.data.bound}}
                    <DButton class="btn-default" @action={{this.unbind}} @label="vsl.sync.unbind" @disabled={{this.busy}} />
                  {{/if}}
                </div>
              </form>
            {{/if}}
            {{#each this.data.items as |row|}}
              <section class="vsl-sync-conflict">
                <h3><code>{{row.key}}</code> · {{fieldLabel row.field}}</h3>
                <strong>{{i18n "vsl.sync.local"}}</strong><pre>{{row.local}}</pre>
                <strong>{{i18n "vsl.sync.remote"}}</strong><pre>{{row.remote}}</pre>
                <div class="vsl-actions">
                  <DButton class="btn-default" @action={{fn this.resolve row "local"}} @label="vsl.sync.keep" @disabled={{this.busy}} />
                  <DButton class="btn-default" @action={{fn this.resolve row "remote"}} @label="vsl.sync.accept" @disabled={{this.busy}} />
                </div>
              </section>
            {{/each}}
            <VslPagination @data={{this.data}} @change={{this.load}} />
          {{else if this.busy}}<p role="status">{{i18n "loading"}}</p>{{/if}}
          <div class="vsl-actions">
            <DButton class="btn-default" @icon="rotate-left" @label="vsl.reload" @action={{this.open}} @disabled={{this.busy}} />
          </div>
        </div>
      </:body>
    </DModal>
  </template>
}
