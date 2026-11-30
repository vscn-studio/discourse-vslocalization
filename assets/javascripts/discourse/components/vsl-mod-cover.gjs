import Component from "@glimmer/component";
import { tracked } from "@glimmer/tracking";
import { on } from "@ember/modifier";
import { action } from "@ember/object";
import dIcon from "discourse/ui-kit/helpers/d-icon";

export default class VslModCover extends Component {
  @tracked failedUrl;

  get logo() {
    const url = this.args.project.metadata.logo;
    return url !== this.failedUrl && url;
  }

  @action
  failed(event) {
    this.failedUrl = event.target.getAttribute("src");
  }

  <template>
    <span class="vsl-cover" aria-hidden="true">
      {{#if this.logo}}
        <img
          src={{this.logo}}
          alt=""
          loading="lazy"
          {{on "error" this.failed}}
        />
      {{else}}
        {{dIcon "cubes"}}
      {{/if}}
    </span>
  </template>
}
