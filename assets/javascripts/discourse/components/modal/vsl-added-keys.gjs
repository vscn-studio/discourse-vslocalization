import Component from "@glimmer/component";
import { tracked } from "@glimmer/tracking";
import { fn } from "@ember/helper";
import { on } from "@ember/modifier";
import { action } from "@ember/object";
import didInsert from "@ember/render-modifiers/modifiers/did-insert";
import { schedule } from "@ember/runloop";
import { ajax } from "discourse/lib/ajax";
import { extractError } from "discourse/lib/ajax-error";
import DButton from "discourse/ui-kit/d-button";
import DModal from "discourse/ui-kit/d-modal";
import { i18n } from "discourse-i18n";
import VslPagination from "../vsl-pagination";

export default class VslAddedKeys extends Component {
  @tracked data;
  @tracked busy = false;
  @tracked error;
  username = "";

  get entriesUrl() {
    return "/l10n/" + this.args.model.project.id + "/entries";
  }

  @action
  open() {
    schedule("afterRender", this, this.load, 1);
  }

  @action
  search(event) {
    event.preventDefault();
    this.username = new FormData(event.currentTarget).get("username").trim();
    return this.load(1);
  }

  @action
  async load(page = 1) {
    if (this.busy || this.isDestroying || this.isDestroyed) {
      return;
    }
    this.busy = true;
    this.error = null;
    try {
      this.data = await ajax(this.entriesUrl + "/added.json", {
        data: { page, username: this.username },
      });
    } catch (error) {
      this.error = extractError(error);
    } finally {
      this.busy = false;
    }
  }

  @action
  async toggle(entry, event) {
    const checkbox = event.currentTarget;
    const included = checkbox.checked;
    checkbox.checked = entry.included;
    if (this.busy) {
      return;
    }
    this.busy = true;
    this.error = null;
    try {
      const result = await ajax(
        this.entriesUrl + "/" + entry.id + "/inclusion.json",
        {
          type: "PUT",
          data: { included, version: entry.version },
        }
      );
      this.replace(entry.id, result.entry);
      await this.args.model.refresh();
    } catch (error) {
      const latest = error.jqXHR?.responseJSON?.entry;
      if (latest) {
        this.replace(entry.id, latest);
      }
      this.error = extractError(error);
    } finally {
      this.busy = false;
    }
  }

  replace(id, update) {
    this.data = {
      ...this.data,
      items: this.data.items.map((item) =>
        item.id === id ? { ...item, ...update } : item
      ),
    };
  }

  <template>
    <DModal @title={{i18n "vsl.manage_keys"}} @closeModal={{@closeModal}}>
      <:body>
        <section class="vsl-key-manager" {{didInsert this.open}}>
          <form class="vsl-key-search" {{on "submit" this.search}}>
            <label><span>{{i18n "vsl.added_by"}}</span>
              <input
                type="search"
                class="form-kit__control-input"
                name="username"
                maxlength="200"
                placeholder={{i18n "vsl.username"}}
              />
            </label>
            <DButton
              class="btn-default"
              @type="submit"
              @icon="magnifying-glass"
              @label="vsl.search"
              @disabled={{this.busy}}
            />
          </form>
          {{#if this.error}}<p
              role="alert"
              class="vsl-error"
            >{{this.error}}</p>{{/if}}
          {{#if this.data}}
            <fieldset class="vsl-key-inclusion">
              <legend>{{i18n "vsl.included_keys"}}</legend>
              <ul class="vsl-added-keys">
                {{#each this.data.items key="id" as |item|}}
                  <li class="vsl-managed-key">
                    <label class="vsl-key-heading">
                      <input
                        type="checkbox"
                        checked={{item.included}}
                        disabled={{this.busy}}
                        aria-label={{i18n "vsl.include_key" key=item.key}}
                        title={{i18n "vsl.include_key" key=item.key}}
                        {{on "change" (fn this.toggle item)}}
                      />
                      <code>{{item.key}}</code>
                      <small>{{if
                          item.added_by
                          item.added_by
                          (i18n "vsl.deleted_user")
                        }}</small>
                    </label>
                    <dl class="vsl-key-texts">
                      {{#if item.source}}<div><dt>{{i18n "vsl.source"}}</dt><dd
                          >{{item.source}}</dd></div>{{/if}}
                      {{#if item.target}}<div><dt>{{i18n "vsl.target"}}</dt><dd
                          >{{item.target}}</dd></div>{{/if}}
                    </dl>
                  </li>
                {{else}}
                  <li class="vsl-empty">{{i18n "vsl.no_added_keys"}}</li>
                {{/each}}
              </ul>
            </fieldset>
            <VslPagination @data={{this.data}} @change={{this.load}} />
          {{else if this.busy}}
            <p role="status">{{i18n "loading"}}</p>
          {{/if}}
        </section>
      </:body>
    </DModal>
  </template>
}
