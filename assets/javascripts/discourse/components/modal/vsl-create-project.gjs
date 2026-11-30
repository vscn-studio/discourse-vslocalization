import Component from "@glimmer/component";
import { tracked } from "@glimmer/tracking";
import { on } from "@ember/modifier";
import { action } from "@ember/object";
import { service } from "@ember/service";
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

  @action
  async submit(event) {
    event.preventDefault();
    if (this.busy) {
      return;
    }
    const data = new FormData(event.currentTarget);
    if (!data.get("file")?.name) {
      data.delete("file");
    }
    this.busy = true;
    this.error = this.existing = null;
    try {
      const { project } = await ajax("/l10n/projects.json", {
        type: "POST",
        data,
        processData: false,
        contentType: false,
      });
      this.open(project.id);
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
    <DModal @title={{i18n "vsl.create_project"}} @closeModal={{@closeModal}}>
      <:body>
        <form id="vsl-create-form" class="vsl-form" {{on "submit" this.submit}}>
          <label><span>{{i18n "vsl.mod_id"}}</span>
            <input
              class="form-kit__control-input"
              name="mod_id"
              type="text"
              required
              maxlength="64"
              pattern="[a-zA-Z][a-zA-Z0-9]*"
              autocomplete="off"
              placeholder={{i18n "vsl.mod_placeholder"}}
            />
          </label>
          <VslLanguageFile @disabled={{this.busy}} />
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
          @label="vsl.create_project"
          @isLoading={{this.busy}}
        /></:footer>
    </DModal>
  </template>
}
