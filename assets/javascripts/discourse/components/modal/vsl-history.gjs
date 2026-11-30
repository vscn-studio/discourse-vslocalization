import Component from "@glimmer/component";
import { tracked } from "@glimmer/tracking";
import { fn } from "@ember/helper";
import { action } from "@ember/object";
import didInsert from "@ember/render-modifiers/modifiers/did-insert";
import { ajax } from "discourse/lib/ajax";
import { extractError } from "discourse/lib/ajax-error";
import { eq, notEq } from "discourse/truth-helpers";
import DButton from "discourse/ui-kit/d-button";
import DModal from "discourse/ui-kit/d-modal";
import { i18n } from "discourse-i18n";
import { displayDate, stateLabel } from "../../lib/vsl-format";
import VslPagination from "../vsl-pagination";

function actionLabel(actionName) {
  return i18n("vsl.revision_" + actionName);
}

export default class VslHistory extends Component {
  @tracked data;
  @tracked busy = false;
  @tracked error;

  @action
  loadFirst() {
    return this.load(1);
  }

  @action
  async load(page) {
    if (this.busy) {
      return;
    }
    this.busy = true;
    this.error = null;
    try {
      this.data = await ajax(this.args.model.url + "/history.json", {
        data: { page },
      });
    } catch (error) {
      this.error = extractError(error);
    } finally {
      this.busy = false;
    }
  }

  @action
  async restore(version) {
    if (this.busy) {
      return;
    }
    this.busy = true;
    this.error = null;
    try {
      await ajax(this.args.model.url + "/restore.json", {
        type: "POST",
        data: { version: this.data.entry.version, restore: version },
      });
      await this.args.model.refresh();
      this.args.closeModal();
    } catch (error) {
      this.error = extractError(error);
    } finally {
      this.busy = false;
    }
  }

  <template>
    <DModal @title={{i18n "vsl.history"}} @closeModal={{@closeModal}}>
      <:body>
        <section class="vsl-history" {{didInsert this.loadFirst}}>
          <code>{{@model.key}}</code>
          {{#if this.error}}<p
              class="vsl-error"
              role="alert"
            >{{this.error}}</p><DButton
              class="btn-default"
              @label="vsl.reload"
              @action={{this.loadFirst}}
            />{{/if}}
          {{#if this.busy}}<p role="status">{{i18n "loading"}}</p>{{/if}}
          {{#each this.data.items key="version" as |rev|}}
            <article>
              <header><strong>#{{rev.version}}
                  ·
                  {{actionLabel rev.action}}</strong>
                <span>{{if
                    rev.username
                    rev.username
                    (i18n "vsl.deleted_user")
                  }}</span>
                <time datetime={{rev.created_at}}>{{displayDate
                    rev.created_at
                  }}</time>
              </header>
              {{#if (notEq rev.before.source rev.after.source)}}
                <div class="vsl-diff"><strong>{{i18n "vsl.source"}}</strong>
                  {{#if rev.before.source}}<del
                    >{{rev.before.source}}</del>{{/if}}
                  <ins>{{rev.after.source}}</ins>
                </div>
              {{/if}}
              {{#if (notEq rev.before.target rev.after.target)}}
                <div class="vsl-diff"><strong>{{i18n "vsl.target"}}</strong>
                  {{#if rev.before.target}}<del
                    >{{rev.before.target}}</del>{{/if}}
                  <ins>{{rev.after.target}}</ins>
                </div>
              {{/if}}
              <footer><span>{{stateLabel rev.after}}</span>
                {{#if @model.canRestore}}{{#unless
                    (eq this.data.entry.version rev.version)
                  }}
                    <DButton
                      class="btn-default"
                      @icon="rotate-left"
                      @label="vsl.restore"
                      @action={{fn this.restore rev.version}}
                      @disabled={{this.busy}}
                    />
                  {{/unless}}{{/if}}
              </footer>
            </article>
          {{/each}}
          {{#if this.data}}<VslPagination
              @data={{this.data}}
              @change={{this.load}}
            />{{/if}}
        </section>
      </:body>
    </DModal>
  </template>
}
