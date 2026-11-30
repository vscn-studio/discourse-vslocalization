import Component from "@glimmer/component";
import { array, fn } from "@ember/helper";
import { on } from "@ember/modifier";
import { action } from "@ember/object";
import { LinkTo } from "@ember/routing";
import { service } from "@ember/service";
import DSegmentedControl from "discourse/components/d-segmented-control";
import { eq } from "discourse/truth-helpers";
import DButton from "discourse/ui-kit/d-button";
import dIcon from "discourse/ui-kit/helpers/d-icon";
import { i18n } from "discourse-i18n";
import { displayDate, options } from "../lib/vsl-format";
import VslCreateProject from "./modal/vsl-create-project";
import VslProjectInfo from "./modal/vsl-project-info";
import VslPagination from "./vsl-pagination";
import VslProgress from "./vsl-progress";

export default class VslCatalog extends Component {
  @service currentUser;
  @service router;
  @service modal;

  get filters() {
    return this.args.data.filters;
  }

  get people() {
    return this.filters.tab === "contributors";
  }

  get tabs() {
    return options("completed", "active", "contributors");
  }

  get progressOptions() {
    return options("zero", "low", "high", "full");
  }

  get sortOptions() {
    return this.people
      ? options("contributions", "updated", "name")
      : options("updated", "progress", "name");
  }

  get createDisabled() {
    return this.currentUser && !this.args.data.can_create;
  }

  get resultCount() {
    return i18n(this.people ? "vsl.people_count" : "vsl.project_count", {
      count: this.args.data.total_results,
    });
  }

  @action
  search(event) {
    event.preventDefault();
    const data = Object.fromEntries(new FormData(event.currentTarget));
    if (data.progress) {
      data.tab = data.progress === "full" ? "completed" : "active";
    }
    return this.go({ ...data, page: 1 });
  }

  @action
  changeTab(tab) {
    return this.go({ tab, sort: "", progress: "", page: 1 });
  }

  @action
  reset() {
    return this.go({ q: "", contributor: "", progress: "", sort: "", page: 1 });
  }

  @action
  changePage(page) {
    return this.go({ page });
  }

  go(queryParams) {
    return this.router.transitionTo("l10n", { queryParams });
  }

  @action
  createProject() {
    if (!this.currentUser) {
      return this.router.transitionTo("login");
    }
    this.modal.show(VslCreateProject);
  }

  @action
  showInfo(project) {
    this.modal.show(VslProjectInfo, { model: project });
  }

  <template>
    <section class="vsl-page vsl-catalog">
      <h1>{{i18n "vsl.title"}}</h1>
      {{#each (array this.filters) key="@identity" as |filters|}}
        <form
          class="vsl-filters"
          {{on "submit" this.search}}
          {{on "reset" this.reset}}
        >
          <label class="vsl-search"><span>{{i18n "vsl.mod_search"}}</span>
            <input
              type="search"
              name="q"
              value={{filters.q}}
              placeholder={{i18n "vsl.mod_search_hint"}}
              maxlength="200"
            />
          </label>
          {{#unless this.people}}
            <label><span>{{i18n "vsl.progress"}}</span><select name="progress">
                <option value="">{{i18n "vsl.any_progress"}}</option>
                {{#each this.progressOptions as |choice|}}<option
                    value={{choice.value}}
                    selected={{eq filters.progress choice.value}}
                  >{{choice.label}}</option>{{/each}}
              </select></label>
          {{/unless}}
          <label><span>{{i18n "vsl.contributor"}}</span>
            <input
              type="search"
              name="contributor"
              value={{filters.contributor}}
              maxlength="200"
              placeholder={{i18n "vsl.username"}}
            />
          </label>
          <label><span>{{i18n "vsl.sort"}}</span><select name="sort">
              {{#each this.sortOptions as |choice|}}<option
                  value={{choice.value}}
                  selected={{eq filters.sort choice.value}}
                >{{choice.label}}</option>{{/each}}
            </select></label>
          <div class="vsl-actions">
            <DButton
              @type="submit"
              @label="vsl.search"
              @icon="magnifying-glass"
            />
            <DButton @type="reset" @title="vsl.reset" @icon="rotate-left" />
          </div>
        </form>
      {{/each}}
      <div class="vsl-toolbar">
        <DSegmentedControl
          @name="vsl-view"
          @label="vsl.views"
          @items={{this.tabs}}
          @value={{this.filters.tab}}
          @onSelect={{this.changeTab}}
        />
        <span class="vsl-muted" role="status">{{this.resultCount}}</span>
        <DButton
          class="btn-primary vsl-end"
          @icon="plus"
          @label="vsl.create_project"
          @disabled={{this.createDisabled}}
          @action={{this.createProject}}
        />
      </div>
      {{#if this.people}}
        <div class="vsl-people">
          {{#each @data.items key="username" as |person|}}
            <div class="vsl-person">
              <LinkTo
                @route="user.summary"
                @model={{person.username}}
              >{{person.username}}</LinkTo>
              <span>{{i18n "vsl.edits_count" count=person.edits}}
                ·
                {{i18n "vsl.project_count" count=person.mods}}</span>
              <time datetime={{person.last_edit}}>{{displayDate
                  person.last_edit
                }}</time>
            </div>
          {{else}}<p class="vsl-empty">{{i18n "vsl.no_people"}}</p>{{/each}}
        </div>
      {{else}}
        <div class="vsl-list">
          {{#each @data.items key="id" as |project|}}
            <article class="vsl-mod-row">
              {{#if project.metadata.logo}}<img
                  class="vsl-cover"
                  src={{project.metadata.logo}}
                  loading="lazy"
                  alt=""
                />
              {{else}}<span class="vsl-cover vsl-fallback">{{dIcon
                    "cubes"
                  }}</span>{{/if}}
              <div class="vsl-mod-info">
                <LinkTo
                  @route="l10n-project"
                  @model={{project.id}}
                >{{project.name}}</LinkTo>
                <div class="vsl-meta"><code>{{project.mod_id}}</code>
                  {{#if project.metadata.author}}<span
                    >{{project.metadata.author}}</span>{{/if}}
                  {{#if project.metadata.release}}<span
                    >{{project.metadata.release}}</span>{{/if}}
                </div>
              </div>
              <div class="vsl-mod-progress"><VslProgress @project={{project}} />
                <small>{{i18n
                    "vsl.confirmed_of"
                    done=project.confirmed
                    total=project.total
                  }}</small>
              </div>
              <div class="vsl-actions">
                <LinkTo
                  @route="l10n-project"
                  @model={{project.id}}
                  class="btn btn-flat btn-icon"
                  title={{i18n "vsl.join"}}
                  aria-label={{i18n "vsl.join"}}
                >{{dIcon "pen-to-square"}}</LinkTo>
                <DButton
                  class="btn-flat"
                  @icon="circle-info"
                  @title="vsl.info"
                  @action={{fn this.showInfo project}}
                />
              </div>
            </article>
          {{else}}<p class="vsl-empty">{{i18n "vsl.no_projects"}}</p>{{/each}}
        </div>
      {{/if}}
      <VslPagination @data={{@data}} @change={{this.changePage}} />
    </section>
  </template>
}
