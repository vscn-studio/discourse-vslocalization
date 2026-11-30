import Component from "@glimmer/component";
import { tracked } from "@glimmer/tracking";
import { array } from "@ember/helper";
import { on } from "@ember/modifier";
import { action } from "@ember/object";
import { LinkTo } from "@ember/routing";
import { service } from "@ember/service";
import { ajax } from "discourse/lib/ajax";
import { popupAjaxError } from "discourse/lib/ajax-error";
import { eq } from "discourse/truth-helpers";
import DButton from "discourse/ui-kit/d-button";
import dIcon from "discourse/ui-kit/helpers/d-icon";
import { i18n } from "discourse-i18n";
import { options } from "../lib/vsl-format";
import VslAddEntry from "./modal/vsl-add-entry";
import VslEntry from "./vsl-entry";
import VslPagination from "./vsl-pagination";
import VslProgress from "./vsl-progress";

export default class VslWorkspace extends Component {
  @service currentUser;
  @service router;
  @service modal;

  @tracked retrying = false;

  get project() {
    return this.args.data.project;
  }

  get importMessage() {
    const state = this.project.import_state;
    return state === "ready" ? null : i18n("vsl.import_" + state);
  }

  get canRetry() {
    return (
      this.args.data.can_edit &&
      ["empty", "not_found", "failed"].includes(this.project.import_state)
    );
  }

  get states() {
    return options("untranslated", "review", "confirmed");
  }

  @action
  refresh() {
    return this.router.refresh("l10n-project");
  }

  @action
  addEntry() {
    this.modal.show(VslAddEntry, {
      model: { project: this.project, refresh: this.refresh },
    });
  }

  @action
  async retryImport() {
    this.retrying = true;
    try {
      await ajax("/l10n/" + this.project.id + "/import.json", { type: "POST" });
      await this.refresh();
    } catch (error) {
      popupAjaxError(error);
    } finally {
      this.retrying = false;
    }
  }

  @action
  search(event) {
    event.preventDefault();
    this.router.transitionTo("l10n-project", this.project.id, {
      queryParams: {
        ...Object.fromEntries(new FormData(event.currentTarget)),
        page: 1,
      },
    });
  }

  @action
  changePage(page) {
    this.router.transitionTo("l10n-project", this.project.id, {
      queryParams: { page },
    });
  }

  <template>
    <section class="vsl-page vsl-workspace">
      <LinkTo class="vsl-back" @route="l10n">{{dIcon "chevron-left"}}
        {{i18n "vsl.sidebar"}}</LinkTo>
      <div class="vsl-toolbar">
        <h1>{{this.project.name}}</h1>
        <div class="vsl-actions vsl-end">
          {{#unless this.currentUser}}
            <LinkTo class="btn btn-primary" @route="login">{{i18n
                "vsl.login_to_join"
              }}</LinkTo>
          {{/unless}}
          {{#if @data.can_edit}}<DButton
              @action={{this.addEntry}}
              @icon="plus"
              @label="vsl.add_key"
            />{{/if}}
          <span title={{i18n "vsl.push_pending"}}><DButton
              @disabled={{true}}
              @icon="cloud-arrow-up"
              @label="vsl.push"
              @title="vsl.push_pending"
            /></span>
        </div>
      </div>
      <div class="vsl-workspace-summary">
        <code>{{this.project.mod_id}}</code><span
        >{{this.project.source_language}}
          →
          {{this.project.target_language}}</span>
        <VslProgress @project={{this.project}} />
        <span>{{i18n
            "vsl.confirmed_of"
            done=this.project.confirmed
            total=this.project.total
          }}</span>
      </div>
      {{#if this.importMessage}}
        <div class="vsl-notice" role="status">{{this.importMessage}}
          {{#if this.canRetry}}<DButton
              @label="vsl.retry_import"
              @action={{this.retryImport}}
              @isLoading={{this.retrying}}
            />{{/if}}
        </div>
      {{/if}}
      {{#each (array @data.filters) key="@identity" as |filters|}}
        <form class="vsl-filters" {{on "submit" this.search}}>
          <label class="vsl-search"><span>{{i18n "vsl.key_search"}}</span>
            <input
              type="search"
              name="q"
              value={{filters.q}}
              maxlength="200"
              placeholder={{i18n "vsl.key_search_hint"}}
            />
          </label>
          <label><span>{{i18n "vsl.state"}}</span><select name="state">
              <option value="">{{i18n "vsl.all_states"}}</option>
              {{#each this.states as |choice|}}<option
                  value={{choice.value}}
                  selected={{eq filters.state choice.value}}
                >{{choice.label}}</option>{{/each}}
            </select></label>
          <DButton
            @type="submit"
            @icon="magnifying-glass"
            @label="vsl.search"
          />
        </form>
      {{/each}}
      <div class="vsl-entry-list">
        {{#each @data.items key="id" as |entry|}}
          <VslEntry
            @entry={{entry}}
            @project={{this.project}}
            @canEdit={{@data.can_edit}}
            @aiEnabled={{@data.ai_enabled}}
            @refresh={{this.refresh}}
          />
        {{else}}<p class="vsl-empty">{{i18n "vsl.no_keys"}}</p>{{/each}}
      </div>
      <VslPagination @data={{@data}} @change={{this.changePage}} />
    </section>
  </template>
}
