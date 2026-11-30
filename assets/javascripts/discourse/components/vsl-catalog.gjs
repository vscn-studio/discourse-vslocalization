import Component from "@glimmer/component";
import { fn } from "@ember/helper";
import { on } from "@ember/modifier";
import { action } from "@ember/object";
import { LinkTo } from "@ember/routing";
import { service } from "@ember/service";
import DSegmentedControl from "discourse/components/d-segmented-control";
import { ajax } from "discourse/lib/ajax";
import DButton from "discourse/ui-kit/d-button";
import dAvatar from "discourse/ui-kit/helpers/d-avatar";
import dIcon from "discourse/ui-kit/helpers/d-icon";
import { i18n } from "discourse-i18n";
import { options } from "../lib/vsl-format";
import VslContributor from "./modal/vsl-contributor";
import VslCreateProject from "./modal/vsl-create-project";
import VslProjectInfo from "./modal/vsl-project-info";
import VslFilters from "./vsl-filters";
import VslModCover from "./vsl-mod-cover";
import VslModLink from "./vsl-mod-link";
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

  get createDisabled() {
    return this.currentUser && !this.args.data.can_create;
  }

  get resultCount() {
    return i18n(this.people ? "vsl.people_count" : "vsl.project_count", {
      count: this.args.data.total_results,
    });
  }

  @action
  search({ q, progress, contributor, sort }) {
    const tab = progress
      ? progress === "full"
        ? "completed"
        : "active"
      : this.filters.tab;
    return this.go({
      tab,
      q: q || "",
      contributor: contributor || "",
      sort,
      progress: progress || "",
      page: 1,
    });
  }

  @action
  changeTab(tab) {
    return this.go({ tab, sort: "", progress: "", page: 1 });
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

  @action
  async showContributor(person) {
    const url = "/l10n/contributors/" + person.id;
    let lastVote;
    await this.modal.show(VslContributor, {
      model: {
        person,
        url,
        vote(direction) {
          lastVote = ajax(url + "/vote.json", {
            type: "PUT",
            data: { direction },
          });
          return lastVote;
        },
      },
    });
    if (lastVote) {
      // Closing the modal can race the last vote. Refresh the ranked page after it settles.
      await Promise.allSettled([lastVote]);
      if (!this.isDestroying && !this.isDestroyed && this.people) {
        await this.router.refresh("l10n");
      }
    }
  }

  <template>
    <section class="vsl-page vsl-catalog">
      <h1>{{i18n "vsl.title"}}</h1>
      <VslFilters
        @filters={{this.filters}}
        @people={{this.people}}
        @apply={{this.search}}
      />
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
        {{#if @data.items.length}}
          <ul class="vsl-people" aria-label={{i18n "vsl.contributors"}}>
            {{#each @data.items key="id" as |person|}}
              <li><button
                  class="btn-transparent vsl-avatar-button"
                  type="button"
                  aria-haspopup="dialog"
                  title={{person.username}}
                  aria-label={{i18n
                    "vsl.open_contributor"
                    username=person.username
                  }}
                  {{on "click" (fn this.showContributor person)}}
                >
                  {{dAvatar person imageSize="large"}}
                </button></li>
            {{/each}}
          </ul>
        {{else}}<p class="vsl-empty">{{i18n "vsl.no_people"}}</p>{{/if}}
      {{else}}
        <div class="vsl-list">
          {{#each @data.items key="id" as |project|}}
            <article class="vsl-mod-row">
              <VslModCover @project={{project}} />
              <div class="vsl-mod-info">
                <h2>
                  {{#if project.metadata.official_url}}
                    <a
                      href={{project.metadata.official_url}}
                      target="_blank"
                      rel="noopener noreferrer"
                    >{{project.name}}</a>
                  {{else}}{{project.name}}{{/if}}
                </h2>
                <div class="vsl-meta">
                  <code>{{project.mod_id}}</code>
                  <span>{{i18n
                      "vsl.by_author"
                      author=(if
                        project.metadata.author
                        project.metadata.author
                        (i18n "vsl.unknown_author")
                      )
                    }}</span>
                  {{#if project.metadata.release}}<span
                    >{{project.metadata.release}}</span>{{/if}}
                </div>
                <VslModLink @project={{project}} />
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
