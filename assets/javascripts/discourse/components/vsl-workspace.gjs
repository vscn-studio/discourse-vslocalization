import Component from "@glimmer/component";
import { tracked } from "@glimmer/tracking";
import { array } from "@ember/helper";
import { action } from "@ember/object";
import { LinkTo } from "@ember/routing";
import { service } from "@ember/service";
import { ajax } from "discourse/lib/ajax";
import { popupAjaxError } from "discourse/lib/ajax-error";
import DButton from "discourse/ui-kit/d-button";
import dIcon from "discourse/ui-kit/helpers/d-icon";
import { i18n } from "discourse-i18n";
import VslAddEntry from "./modal/vsl-add-entry";
import VslImportFile from "./modal/vsl-import-file";
import VslAiBatch from "./vsl-ai-batch";
import VslEntry from "./vsl-entry";
import VslFilters from "./vsl-filters";
import VslPagination from "./vsl-pagination";
import VslProgress from "./vsl-progress";

export default class VslWorkspace extends Component {
  @service currentUser;
  @service router;
  @service modal;
  @service dialog;

  @tracked lastImport;

  get project() {
    return this.args.data.project;
  }

  get importMessage() {
    if (this.lastImport?.id === this.project.id) {
      return i18n("vsl.import_result", this.lastImport.result);
    }
    return this.project.total === 0 ? i18n("vsl.awaiting_upload") : null;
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
  importFile() {
    this.modal.show(VslImportFile, {
      model: { project: this.project, onImport: this.afterImport },
    });
  }

  @action
  async afterImport(id, result) {
    this.lastImport = { id, result };
    await this.refresh();
  }

  @action
  deleteProject() {
    const project = this.project;
    this.dialog.deleteConfirm({
      message: i18n("vsl.confirm_delete_project", {
        mod: project.mod_id,
        total: project.total,
      }),
      didConfirm: async () => {
        try {
          await ajax("/l10n/" + project.id + ".json", { type: "DELETE" });
          await this.router.transitionTo("l10n");
        } catch (error) {
          popupAjaxError(error);
        }
      },
    });
  }

  @action
  search({ q, state }) {
    return this.router.transitionTo("l10n-project", this.project.id, {
      queryParams: { q: q || "", state: state || "", page: 1 },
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
          {{#if @data.can_edit}}
            <DButton
              class="btn-default"
              @action={{this.importFile}}
              @icon="file-import"
              @label="vsl.import_file"
            />
            <DButton
              class="btn-default"
              @action={{this.addEntry}}
              @icon="plus"
              @label="vsl.add_key"
            />{{/if}}
          <span title={{i18n "vsl.push_pending"}}><DButton
              class="btn-default"
              @disabled={{true}}
              @icon="cloud-arrow-up"
              @label="vsl.push"
              @title="vsl.push_pending"
            /></span>
          {{#if @data.can_delete}}
            <DButton
              class="btn-flat btn-danger"
              @action={{this.deleteProject}}
              @icon="trash-can"
              @ariaLabel="vsl.delete_project"
              @title="vsl.delete_project"
            />
          {{/if}}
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
        <div class="vsl-notice" role="status">{{this.importMessage}}</div>
      {{/if}}
      {{#each (array this.project) key="id" as |project|}}
        <VslAiBatch
          @project={{project}}
          @initial={{@data.ai_batch}}
          @canEdit={{@data.can_edit}}
          @enabled={{@data.ai_batch_enabled}}
          @disabledReason={{@data.ai_batch_disabled_reason}}
          @refresh={{this.refresh}}
        />
      {{/each}}
      <VslFilters
        @filters={{@data.filters}}
        @workspace={{true}}
        @apply={{this.search}}
      />
      <div class="vsl-entry-list">
        {{#each @data.items key="id" as |entry|}}
          <VslEntry
            @entry={{entry}}
            @project={{this.project}}
            @canEdit={{@data.can_edit}}
            @aiEnabled={{@data.ai_enabled}}
            @aiDisabledReason={{@data.ai_disabled_reason}}
            @refresh={{this.refresh}}
          />
        {{else}}
          {{#if this.project.total}}<p class="vsl-empty">{{i18n
                "vsl.no_keys"
              }}</p>{{/if}}
        {{/each}}
      </div>
      <VslPagination @data={{@data}} @change={{this.changePage}} />
    </section>
  </template>
}
