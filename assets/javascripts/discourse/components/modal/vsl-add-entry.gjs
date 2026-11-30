import Component from "@glimmer/component";
import { tracked } from "@glimmer/tracking";
import { on } from "@ember/modifier";
import { action } from "@ember/object";
import { ajax } from "discourse/lib/ajax";
import { extractError } from "discourse/lib/ajax-error";
import DButton from "discourse/ui-kit/d-button";
import DModal from "discourse/ui-kit/d-modal";
import { i18n } from "discourse-i18n";

export default class VslAddEntry extends Component {
  @tracked error;
  @tracked busy = false;

  @action
  async submit(event) {
    event.preventDefault();
    if (this.busy) {
      return;
    }
    this.busy = true;
    this.error = null;
    try {
      const data = Object.fromEntries(new FormData(event.currentTarget));
      const { entry } = await ajax(
        "/l10n/" + this.args.model.project.id + "/entries.json",
        {
          type: "POST",
          data,
        }
      );
      await this.args.model.afterAdd(entry);
      this.args.closeModal();
    } catch (error) {
      this.error = extractError(error);
    } finally {
      this.busy = false;
    }
  }

  <template>
    <DModal @title={{i18n "vsl.add_key"}} @closeModal={{@closeModal}}>
      <:body>
        <form
          id="vsl-add-key-form"
          class="vsl-form"
          {{on "submit" this.submit}}
        >
          <label><span>{{i18n "vsl.key"}}</span><input
              class="form-kit__control-input"
              name="key"
              type="text"
              required
              maxlength="512"
              spellcheck="false"
            /></label>
          <label><span>{{i18n "vsl.source"}}
              ·
              {{@model.project.source_language}}</span><textarea
              class="form-kit__control-textarea"
              name="source"
              maxlength="65535"
              rows="3"
            ></textarea></label>
          <label><span>{{i18n "vsl.target"}}
              ·
              {{@model.project.target_language}}</span><textarea
              class="form-kit__control-textarea"
              name="target"
              maxlength="65535"
              rows="3"
            ></textarea></label>
          {{#if this.error}}<p
              class="vsl-error"
              role="alert"
            >{{this.error}}</p>{{/if}}
        </form>
      </:body>
      <:footer><DButton
          class="btn-primary"
          @form="vsl-add-key-form"
          @type="submit"
          @label="vsl.add_key"
          @icon="plus"
          @isLoading={{this.busy}}
        /></:footer>
    </DModal>
  </template>
}
