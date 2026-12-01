import Component from "@glimmer/component";
import { tracked } from "@glimmer/tracking";
import { on } from "@ember/modifier";
import { action } from "@ember/object";
import { cancel, debounce, schedule } from "@ember/runloop";
import { service } from "@ember/service";
import didInsert from "@ember/render-modifiers/modifiers/did-insert";
import { ajax } from "discourse/lib/ajax";
import { extractError } from "discourse/lib/ajax-error";
import DButton from "discourse/ui-kit/d-button";
import DModal from "discourse/ui-kit/d-modal";
import { i18n } from "discourse-i18n";
import VslLanguageFile from "../vsl-language-file";

export default class VslCreateProject extends Component {
  @service router;

  @tracked busy = false;
  @tracked error;
  @tracked existing;
  @tracked modId = this.args.model?.project?.mod_id || "";
  @tracked versions = [];
  @tracked choice = "";
  @tracked checking = false;
  @tracked lookupFailed = false;

  get manual() {
    return this.choice === "__manual" || (!this.checking && !this.versions.length);
  }

  @action
  changeMod(event) {
    this.modId = event.target.value.trim().toLowerCase();
    this.existing = this.error = null;
    this.lookupVersions();
  }

  @action
  initializeLookup() {
    if (this.modId) {
      schedule("afterRender", this, this.lookupVersions);
    }
  }

  @action
  lookupVersions() {
    cancel(this.timer);
    this.versions = [];
    this.choice = "";
    this.lookupFailed = false;
    this.checking = /^[a-z][a-z0-9]{0,63}$/.test(this.modId);
    if (this.checking) {
      this.timer = debounce(this, this.loadVersions, this.modId, 350);
    }
  }

  async loadVersions(id) {
    try {
      const { versions } = await ajax("/l10n/versions.json", { data: { mod_id: id } });
      if (!this.isDestroying && id === this.modId) {
        this.versions = versions;
      }
    } catch {
      if (!this.isDestroying && id === this.modId) {
        this.lookupFailed = true;
      }
    } finally {
      if (!this.isDestroying && id === this.modId) {
        this.checking = false;
      }
    }
  }

  willDestroy() {
    super.willDestroy(...arguments);
    cancel(this.timer);
  }

  @action
  choose(event) {
    this.choice = event.target.value;
    this.error = this.existing = null;
  }

  @action
  async submit(event) {
    event.preventDefault();
    if (this.busy || this.checking) {
      return;
    }
    const data = new FormData(event.currentTarget);
    if (!data.get("file")?.name) {
      data.delete("file");
    }
    this.busy = true;
    this.error = this.existing = null;
    try {
      const legacy = this.args.model?.project;
      const { project } = await ajax(legacy ? "/l10n/" + legacy.id + "/version.json" : "/l10n/projects.json", {
        type: legacy ? "PUT" : "POST",
        data,
        processData: false,
        contentType: false,
      });
      if (legacy) {
        await this.args.model.refresh();
        this.args.closeModal();
      } else {
        this.open(project.id);
      }
    } catch (error) {
      this.error = extractError(error);
      this.existing = error.jqXHR?.responseJSON?.project_id;
    } finally {
      this.busy = false;
    }
  }

  open(id) {
    this.args.closeModal();
    this.router.transitionTo("l10n-project", id);
  }

  @action
  openExisting() {
    this.open(this.existing);
  }

  <template>
    <DModal @title={{i18n (if @model.project "vsl.confirm_version" "vsl.create_project")}} @closeModal={{@closeModal}}>
      <:body>
        <form id="vsl-create-form" class="vsl-form" {{on "submit" this.submit}}>
          <label><span>{{i18n "vsl.mod_id"}}</span>
            <input
              class="form-kit__control-input"
              name="mod_id"
              value={{this.modId}}
              readonly={{@model.project}}
              {{didInsert this.initializeLookup}}
              {{on "input" this.changeMod}}
              type="text"
              required
              maxlength="64"
              pattern="[a-zA-Z][a-zA-Z0-9]*"
              autocomplete="off"
              placeholder={{i18n "vsl.mod_placeholder"}}
            />
          </label>
          {{#if this.checking}}
            <p role="status">{{i18n "vsl.finding_versions"}}</p>
          {{else}}
            {{#if this.versions.length}}
              <label><span>{{i18n "vsl.project_version"}}</span>
                <select class="form-kit__control-input" name={{unless this.manual "version"}} required {{on "change" this.choose}}>
                  <option value="">{{i18n "vsl.choose_version"}}</option>
                  {{#each this.versions as |version|}}<option value={{version}}>{{version}}</option>{{/each}}
                  <option value="__manual">{{i18n "vsl.other_version"}}</option>
                </select>
              </label>
            {{/if}}
            {{#if this.manual}}
              <label><span>{{i18n "vsl.project_version"}}</span>
                <input class="form-kit__control-input" name="version" required maxlength="100" autocomplete="off" />
              </label>
            {{/if}}
            {{#if this.lookupFailed}}<p role="status">{{i18n "vsl.version_lookup_failed"}}</p>{{/if}}
          {{/if}}
          {{#unless @model.project}}<VslLanguageFile @disabled={{this.busy}} />{{/unless}}
          {{#if this.error}}<p
              role="alert"
              class="vsl-error"
            >{{this.error}}</p>{{/if}}
          {{#if this.existing}}<DButton
              class="btn-default"
              @action={{this.openExisting}}
              @label="vsl.open_existing"
            />{{/if}}
        </form>
      </:body>
      <:footer><DButton
          class="btn-primary"
          @type="submit"
          @form="vsl-create-form"
          @icon="plus"
          @label={{if @model.project "vsl.confirm_version" "vsl.create_project"}}
          @disabled={{this.checking}}
          @isLoading={{this.busy}}
        /></:footer>
    </DModal>
  </template>
}
