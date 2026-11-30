import Component from "@glimmer/component";
import { cached } from "@glimmer/tracking";
import { fn } from "@ember/helper";
import { action } from "@ember/object";
import Form from "discourse/form-kit/components/fk/form";
import DButton from "discourse/ui-kit/d-button";
import { i18n } from "discourse-i18n";
import { options } from "../lib/vsl-format";

export default class VslFilters extends Component {
  get defaultSort() {
    return this.args.people ? "support" : "updated";
  }

  @cached
  get formData() {
    const { q, state, progress, sort, contributor } = this.args.filters;
    return this.args.workspace
      ? { q, state }
      : { q, progress, contributor, sort: sort || this.defaultSort };
  }

  get statusOptions() {
    return this.args.workspace
      ? options("untranslated", "review", "confirmed")
      : options("zero", "low", "high", "full");
  }

  get sortOptions() {
    return this.args.people
      ? options("support", "contributions", "updated", "name")
      : options("updated", "progress", "name");
  }

  skipDirtyCheck() {
    return false;
  }

  @action
  async reset(setProperties) {
    const values = this.args.workspace
      ? { q: "", state: "" }
      : { q: "", progress: "", contributor: "", sort: this.defaultSort };
    await setProperties(values);
    return this.args.apply(values);
  }

  <template>
    <Form
      @data={{this.formData}}
      @onSubmit={{@apply}}
      @onDirtyCheck={{this.skipDirtyCheck}}
      class="vsl-filters"
      as |form|
    >
      <div class="vsl-filter-fields">
        <form.Field
          @name="q"
          @title={{i18n (if @workspace "vsl.key_search" "vsl.mod_search")}}
          @type="input"
          as |field|
        >
          <field.Control
            @type="search"
            placeholder={{i18n
              (if @workspace "vsl.key_search_hint" "vsl.mod_search_hint")
            }}
            maxlength="200"
          />
        </form.Field>
        {{#unless @people}}
          <form.Field
            @name={{if @workspace "state" "progress"}}
            @title={{i18n (if @workspace "vsl.state" "vsl.progress")}}
            @type="select"
            as |field|
          >
            <field.Control
              @nonePlaceholder={{i18n
                (if @workspace "vsl.all_states" "vsl.any_progress")
              }}
              as |select|
            >
              {{#each this.statusOptions as |choice|}}
                <select.Option
                  @value={{choice.value}}
                >{{choice.label}}</select.Option>
              {{/each}}
            </field.Control>
          </form.Field>
        {{/unless}}
        {{#unless @workspace}}
          <form.Field
            @name="contributor"
            @title={{i18n "vsl.contributor"}}
            @type="input"
            as |field|
          >
            <field.Control
              @type="search"
              maxlength="200"
              placeholder={{i18n "vsl.username"}}
            />
          </form.Field>
          <form.Field
            @name="sort"
            @title={{i18n "vsl.sort"}}
            @type="select"
            as |field|
          >
            <field.Control @includeNone={{false}} as |select|>
              {{#each this.sortOptions as |choice|}}
                <select.Option
                  @value={{choice.value}}
                >{{choice.label}}</select.Option>
              {{/each}}
            </field.Control>
          </form.Field>
        {{/unless}}
        <div class="vsl-filter-actions">
          <form.Submit @label="vsl.search" />
          <DButton
            class="btn-default"
            @icon="rotate-left"
            @title="vsl.reset"
            @action={{fn this.reset form.setProperties}}
          />
        </div>
      </div>
    </Form>
  </template>
}
