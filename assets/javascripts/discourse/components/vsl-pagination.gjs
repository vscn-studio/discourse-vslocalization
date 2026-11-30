import Component from "@glimmer/component";
import { fn } from "@ember/helper";
import DButton from "discourse/ui-kit/d-button";
import { i18n } from "discourse-i18n";

export default class VslPagination extends Component {
  get previous() {
    return this.args.data.page - 1;
  }

  get next() {
    return this.args.data.page + 1;
  }

  get hasMore() {
    return this.args.data.pages > 1;
  }

  get last() {
    return this.args.data.page >= this.args.data.pages;
  }

  <template>
    {{#if this.hasMore}}
      <nav class="vsl-pages" aria-label={{i18n "vsl.pagination"}}>
        <DButton
          class="btn-default"
          @icon="chevron-left"
          @ariaLabel="vsl.previous"
          @title="vsl.previous"
          @disabled={{unless this.previous true}}
          @action={{fn @change this.previous}}
        />
        <span>{{@data.page}} / {{@data.pages}}</span>
        <DButton
          class="btn-default"
          @icon="chevron-right"
          @ariaLabel="vsl.next"
          @title="vsl.next"
          @disabled={{this.last}}
          @action={{fn @change this.next}}
        />
      </nav>
    {{/if}}
  </template>
}
