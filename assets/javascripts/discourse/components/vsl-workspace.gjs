import Component from "@glimmer/component";
import { tracked } from "@glimmer/tracking";
import { array, fn } from "@ember/helper";
import { on } from "@ember/modifier";
import { action } from "@ember/object";
import { trackedMap, trackedSet } from "@ember/reactive/collections";
import { LinkTo } from "@ember/routing";
import { service } from "@ember/service";
import DMenu from "discourse/float-kit/components/d-menu";
import { ajax } from "discourse/lib/ajax";
import { extractError, popupAjaxError } from "discourse/lib/ajax-error";
import { eq, or } from "discourse/truth-helpers";
import DButton from "discourse/ui-kit/d-button";
import dIcon from "discourse/ui-kit/helpers/d-icon";
import { i18n } from "discourse-i18n";
import VslAddEntry from "./modal/vsl-add-entry";
import VslAddedKeys from "./modal/vsl-added-keys";
import VslCreateProject from "./modal/vsl-create-project";
import VslGithubPr from "./modal/vsl-github-pr";
import VslRepositorySync from "./modal/vsl-repository-sync";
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
  @tracked bulkMode;
  @tracked notice;
  @tracked bulkError;
  @tracked pushing = false;
  drafts = trackedMap();
  busyEntries = trackedSet();

  get dirtyDrafts() {
    return Array.from(this.drafts, ([, draft]) => draft).filter(
      (draft) =>
        draft.source !== draft.base.source || draft.target !== draft.base.target
    );
  }

  get unresolved() {
    return this.dirtyDrafts.filter(
      (draft) => draft.conflict || draft.unavailable
    );
  }

  get editsBusy() {
    return this.bulkMode || this.busyEntries.size > 0;
  }

  get nothingToConfirm() {
    return (
      !this.dirtyDrafts.some((draft) => draft.target.trim()) &&
      this.project.translated <= this.project.confirmed
    );
  }

  @action
  async bulk(mode) {
    if (this.editsBusy) {
      return;
    }
    this.bulkMode = mode;
    this.bulkError = this.notice = null;
    try {
      const drafts = this.dirtyDrafts.map((draft) => ({
        id: draft.base.id,
        version: draft.base.version,
        source: draft.source,
        target: draft.target,
        suggestion_id: draft.suggestionId,
      }));
      const result = await ajax(
        "/l10n/" + this.project.id + "/entries/bulk.json",
        {
          type: "PUT",
          contentType: "application/json",
          data: JSON.stringify({
            mode,
            drafts,
            reviewed_at: this.args.data.reviewed_at,
          }),
        }
      );
      for (const id of result.saved) {
        this.drafts.delete(id);
      }
      for (const entry of result.conflicts) {
        this.drafts.set(entry.id, {
          ...this.drafts.get(entry.id),
          conflict: entry,
          unavailable: false,
        });
      }
      for (const id of result.unavailable) {
        this.drafts.set(id, {
          ...this.drafts.get(id),
          conflict: null,
          unavailable: true,
        });
      }
      this.notice =
        mode === "confirm"
          ? i18n("vsl.bulk_confirmed", { count: result.confirmed })
          : i18n("vsl.bulk_saved", { count: result.saved.length });
      await this.refresh();
    } catch (error) {
      this.bulkError = extractError(error);
    } finally {
      this.bulkMode = null;
    }
  }

  @action
  reviewDraft(draft) {
    return this.search({ q: draft.base.key });
  }

  @action
  discardDraft(id) {
    this.drafts.delete(id);
  }

  @action
  manageKeys() {
    this.modal.show(VslAddedKeys, {
      model: { project: this.project, refresh: this.refresh },
    });
  }

  @action
  async runTool(close, tool) {
    await close({ focusTrigger: false });
    return tool();
  }

  @action
  openRepository() {
    const component = this.args.data.repository_sync ? VslRepositorySync : VslGithubPr;
    this.modal.show(component, { model: { project: this.project, refresh: this.refresh } });
  }

  get project() {
    return this.args.data.project;
  }

  @action
  selectVersion(event) {
    const id = Number(event.target.value);
    const open = () => this.router.transitionTo("l10n-project", id, { queryParams: { q: "", state: "", page: 1 } });
    if (this.dirtyDrafts.length) {
      event.target.value = String(this.project.id);
      this.dialog.confirm({ message: i18n("vsl.switch_unsaved"), didConfirm: open });
    } else {
      open();
    }
  }

  @action
  confirmVersion() {
    this.modal.show(VslCreateProject, { model: { project: this.project, refresh: this.refresh } });
  }

  @action
  async pushVersion() {
    if (this.pushing) {
      return;
    }
    this.pushing = true;
    this.notice = this.bulkError = null;
    try {
      const result = await ajax("/l10n/" + this.project.id + "/repository-sync/push.json", { type: "POST" });
      this.notice = i18n("vsl.sync." + result.status, { version: this.project.version });
      await this.refresh();
    } catch (error) {
      this.bulkError = extractError(error);
    } finally {
      this.pushing = false;
    }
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
      model: { project: this.project, afterAdd: this.afterAdd },
    });
  }

  @action
  async afterAdd(entry) {
    this.notice = entry.included
      ? null
      : i18n("vsl.key_submitted", { key: entry.key });
    await this.refresh();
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
        mod: [project.mod_id, project.version].filter(Boolean).join(" "),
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
      <header class="vsl-workspace-head">
        <div class="vsl-workspace-identity">
          <h1>{{this.project.name}}</h1>
          <div class="vsl-workspace-summary">
            <code>{{this.project.mod_id}}</code>
            <label class="vsl-version-select">
              <span>{{i18n "vsl.project_version"}}</span>
              <select class="form-kit__control-input" disabled={{or this.editsBusy this.pushing}} {{on "change" this.selectVersion}}>
                {{#each @data.versions as |item|}}
                  <option value={{item.id}} selected={{eq item.id this.project.id}}>{{if item.version item.version (i18n "vsl.unknown_version")}}</option>
                {{/each}}
              </select>
            </label>
            {{#unless this.project.version}}
              {{#if @data.can_manage_keys}}
                <DButton class="btn-default" @icon="check" @label="vsl.confirm_version" @action={{this.confirmVersion}} />
              {{/if}}
            {{/unless}}
            <span>{{this.project.source_language}}
              →
              {{this.project.target_language}}</span>
            <div class="vsl-workspace-progress">
              <VslProgress @project={{this.project}} />
              <span>{{i18n
                  "vsl.confirmed_of"
                  done=this.project.confirmed
                  total=this.project.total
                }}</span>
            </div>
          </div>
        </div>
        <div class="vsl-project-actions">
          {{#unless this.currentUser}}
            <LinkTo class="btn btn-primary" @route="login">{{i18n
                "vsl.login_to_join"
              }}</LinkTo>
          {{/unless}}
          {{#if @data.can_edit}}
            {{#if @data.can_push}}
              <DButton class="btn-primary" @icon="cloud-arrow-up" @label="vsl.sync.push_now"
                @isLoading={{this.pushing}} @disabled={{or this.editsBusy this.pushing}} @action={{this.pushVersion}} />
            {{/if}}
            <DButton
              class={{if @data.can_push "btn-default" "btn-primary"}}
              @icon={{if @data.repository_sync "gear" "cloud-arrow-up"}}
              @label={{if @data.repository_sync
                (if @data.repository_conflicts "vsl.sync.needs_review" "vsl.sync.title")
                "vsl.push"
              }}
              @action={{this.openRepository}}
            />
            <DMenu
              @identifier="vsl-project-tools"
              @icon="ellipsis"
              @label={{i18n "vsl.project_tools"}}
              @triggerClass="btn-default"
              @placement="bottom-end"
              @interactive={{true}}
              @autofocus={{true}}
            >
              <:content as |menu|>
                <div class="vsl-tools-menu">
                  <DButton
                    class="btn-flat"
                    @action={{fn this.runTool menu.close this.importFile}}
                    @icon="file-import"
                    @label="vsl.import_file"
                  />
                  <DButton
                    class="btn-flat"
                    @action={{fn this.runTool menu.close this.addEntry}}
                    @icon="plus"
                    @label="vsl.add_key"
                  />
                  {{#if @data.can_manage_keys}}
                    <DButton
                      class="btn-flat"
                      @action={{fn this.runTool menu.close this.manageKeys}}
                      @icon="list-check"
                      @label="vsl.manage_keys"
                    />
                  {{/if}}
                  {{#if @data.can_delete}}
                    <DButton
                      class="btn-flat btn-danger"
                      @action={{fn this.runTool menu.close this.deleteProject}}
                      @icon="trash-can"
                      @label="vsl.delete_project"
                    />
                  {{/if}}
                </div>
              </:content>
            </DMenu>
          {{/if}}
        </div>
      </header>
      {{#if (or @data.can_edit @data.ai_batch)}}
        <div class="vsl-workspace-commands">
          {{#if @data.can_edit}}
            <div class="vsl-actions vsl-bulk-actions">
              <DButton
                class="btn-default"
                @icon="floppy-disk"
                @label="vsl.save_all"
                @title="vsl.save_all_hint"
                @disabled={{or
                  this.editsBusy
                  (unless this.dirtyDrafts.length true)
                }}
                @isLoading={{eq this.bulkMode "save"}}
                @action={{fn this.bulk "save"}}
              />
              <DButton
                class="btn-primary"
                @icon="check"
                @label="vsl.confirm_all"
                @title="vsl.confirm_all_hint"
                @disabled={{or this.editsBusy this.nothingToConfirm}}
                @isLoading={{eq this.bulkMode "confirm"}}
                @action={{fn this.bulk "confirm"}}
              />
            </div>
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
        </div>
      {{/if}}
      {{#if @data.can_edit}}
        {{#if this.notice}}<p
            class="vsl-notice"
            role="status"
          >{{this.notice}}</p>{{/if}}
        {{#if this.bulkError}}<p
            class="vsl-error"
            role="alert"
          >{{this.bulkError}}</p>{{/if}}
        {{#each this.unresolved as |draft|}}
          <div class="vsl-conflict">
            <code>{{draft.base.key}}</code>
            {{#if draft.unavailable}}
              {{i18n "vsl.key_unavailable"}}
              <DButton
                class="btn-default"
                @label="vsl.discard_draft"
                @disabled={{this.editsBusy}}
                @action={{fn this.discardDraft draft.base.id}}
              />
            {{else}}
              <DButton
                class="btn-default"
                @label="vsl.review_conflict"
                @action={{fn this.reviewDraft draft}}
              />
            {{/if}}
          </div>
        {{/each}}
      {{/if}}
      {{#if this.importMessage}}
        <div class="vsl-notice" role="status">{{this.importMessage}}</div>
      {{/if}}
      <VslFilters
        @filters={{@data.filters}}
        @workspace={{true}}
        @apply={{this.search}}
      />
      <div class="vsl-entry-list">
        {{#each @data.items key="id" as |entry|}}
          <VslEntry
            @entry={{entry}}
            @drafts={{this.drafts}}
            @busyEntries={{this.busyEntries}}
            @bulkBusy={{this.bulkMode}}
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
