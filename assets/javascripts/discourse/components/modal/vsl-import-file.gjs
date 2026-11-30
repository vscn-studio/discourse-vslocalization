import Component from "@glimmer/component";
import { tracked } from "@glimmer/tracking";
import { on } from "@ember/modifier";
import { action } from "@ember/object";
import { ajax } from "discourse/lib/ajax";
import { extractError } from "discourse/lib/ajax-error";
import DButton from "discourse/ui-kit/d-button";
import DModal from "discourse/ui-kit/d-modal";
import { i18n } from "discourse-i18n";
import VslLanguageFile from "../vsl-language-file";

export default class VslImportFile extends Component {
  @tracked busy = false;
  @tracked error;

  @action
  async submit(event) {
    event.preventDefault();
    if (this.busy) {
      return;
    }
    const data = new FormData(event.currentTarget);
    this.busy = true;
    this.error = null;
    try {
      const { result } = await ajax(
        "/l10n/" + this.args.model.project.id + "/import.json",
        {
          type: "POST",
          data,
          processData: false,
          contentType: false,
        }
      );
      await this.args.model.onImport(this.args.model.project.id, result);
      this.args.closeModal();
    } catch (error) {
      this.error = extractError(error);
    } finally {
      this.busy = false;
    }
  }

  <template>
    <DModal @title={{i18n "vsl.import_file"}} @closeModal={{@closeModal}}>
      <:body>
        <form id="vsl-import-form" class="vsl-form" {{on "submit" this.submit}}>
          <VslLanguageFile @required={{true}} @disabled={{this.busy}} />
          <small>{{i18n
              "vsl.import_hint"
              source=@model.project.source_language
              target=@model.project.target_language
            }}</small>
          {{#if this.error}}<p
              class="vsl-error"
              role="alert"
            >{{this.error}}</p>{{/if}}
        </form>
      </:body>
      <:footer><DButton
          class="btn-primary"
          @form="vsl-import-form"
          @type="submit"
          @label="vsl.import_file"
          @icon="file-import"
          @isLoading={{this.busy}}
        /></:footer>
    </DModal>
  </template>
}
