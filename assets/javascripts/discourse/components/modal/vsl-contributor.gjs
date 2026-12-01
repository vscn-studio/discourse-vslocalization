import Component from "@glimmer/component";
import { tracked } from "@glimmer/tracking";
import { fn } from "@ember/helper";
import { on } from "@ember/modifier";
import { action } from "@ember/object";
import didInsert from "@ember/render-modifiers/modifiers/did-insert";
import { LinkTo } from "@ember/routing";
import { scheduleOnce } from "@ember/runloop";
import DMenu from "discourse/float-kit/components/d-menu";
import { ajax } from "discourse/lib/ajax";
import { extractError } from "discourse/lib/ajax-error";
import { eq, or } from "discourse/truth-helpers";
import DButton from "discourse/ui-kit/d-button";
import DModal from "discourse/ui-kit/d-modal";
import dAvatar from "discourse/ui-kit/helpers/d-avatar";
import { i18n } from "discourse-i18n";
import { displayDate } from "../../lib/vsl-format";
import VslPagination from "../vsl-pagination";

export default class VslContributor extends Component {
  @tracked data;
  @tracked busy = false;
  @tracked error;
  @tracked voters;
  @tracked votersBusy = false;
  @tracked votersError;

  get person() {
    return this.data?.person || this.args.model.person;
  }

  get revisionCounts() {
    const counts = this.data.actions;
    return ["create", "import", "edit", "ai", "confirm", "restore"]
      .filter((actionName) => counts[actionName])
      .map((actionName) => ({
        label: i18n("vsl.revision_" + actionName),
        count: counts[actionName],
      }));
  }

  get aiShare() {
    const { assisted, known } = this.data.translation;
    return new Intl.NumberFormat(document.documentElement.lang || undefined, {
      style: "percent",
      maximumFractionDigits: 1,
    }).format(assisted / known);
  }

  get voteButtons() {
    const mine = this.data.votes.mine;
    return ["up", "down"].map((direction) => {
      const selected = mine === (direction === "up" ? 1 : -1);
      const icon = selected ? "vote-up-filled" : "vote-up";
      return {
        direction,
        selected,
        icon: document.getElementById(icon) ? icon : "arrow-up",
        label: selected ? "vsl.withdraw_vote" : "vsl.vote_" + direction,
        classes:
          "btn-transparent post-voting-button --" +
          direction +
          "vote" +
          (selected ? " --voted" : ""),
      };
    });
  }

  @action
  firstPage() {
    scheduleOnce("afterRender", this, this.loadPage, 1);
  }

  @action
  async loadPage(page) {
    if (this.isDestroying || this.isDestroyed || this.busy) {
      return;
    }
    this.busy = true;
    this.error = null;
    try {
      this.data = await ajax(this.args.model.url + ".json", { data: { page } });
    } catch (error) {
      this.error = extractError(error);
    } finally {
      this.busy = false;
    }
  }

  @action
  async vote(button) {
    if (this.busy || !this.data.votes.can_vote) {
      return;
    }
    this.busy = true;
    this.error = null;
    try {
      const { votes } = await this.args.model.vote(
        button.selected ? "none" : button.direction
      );
      this.data = { ...this.data, votes };
    } catch (error) {
      this.error = extractError(error);
    } finally {
      this.busy = false;
    }
  }

  @action
  firstVoters() {
    scheduleOnce("afterRender", this, this.loadVoters, 1);
  }

  @action
  async loadVoters(page) {
    if (this.isDestroying || this.isDestroyed || this.votersBusy) {
      return;
    }
    this.votersBusy = true;
    this.votersError = null;
    try {
      this.voters = await ajax(this.args.model.url + "/voters.json", {
        data: { page },
      });
    } catch (error) {
      this.votersError = extractError(error);
    } finally {
      this.votersBusy = false;
    }
  }

  <template>
    <DModal
      @title={{i18n "vsl.contributor_details"}}
      @closeModal={{@closeModal}}
    >
      <:body>
        <section class="vsl-contributor" {{didInsert this.firstPage}}>
          <header class="vsl-contributor-header">
            <div
              class="post-voting-post vsl-contributor-votes"
              role="group"
              aria-label={{i18n "vsl.support"}}
            >
              {{#if this.data}}
                {{#each this.voteButtons key="direction" as |button|}}
                  <DButton
                    class={{button.classes}}
                    @icon={{button.icon}}
                    @title={{button.label}}
                    @ariaLabel={{button.label}}
                    @ariaPressed={{button.selected}}
                    @disabled={{or
                      this.busy
                      (unless this.data.votes.can_vote true)
                    }}
                    @action={{fn this.vote button}}
                  />
                  {{#if (eq button.direction "up")}}
                    {{#if (or this.data.votes.up this.data.votes.down)}}
                      <DMenu
                        @identifier="vsl-contributor-voters"
                        @interactive={{true}}
                        @autofocus={{true}}
                        @triggerClass="post-voting-post__toggle-voters btn-transparent"
                        @title={{i18n "vsl.show_voters"}}
                        @ariaLabel={{i18n "vsl.show_voters"}}
                      >
                        <:trigger>{{this.data.votes.score}}</:trigger>
                        <:content>
                          <div
                            class="vsl-voter-list"
                            {{didInsert this.firstVoters}}
                          >
                            <strong>{{i18n
                                "vsl.vote_totals"
                                up=this.data.votes.up
                                down=this.data.votes.down
                              }}</strong>
                            {{#if this.votersError}}
                              <p
                                class="vsl-error"
                                role="alert"
                              >{{this.votersError}}</p>
                              <DButton
                                class="btn-default"
                                @label="vsl.reload"
                                @action={{this.firstVoters}}
                              />
                            {{else if this.votersBusy}}<span
                                role="status"
                              >{{i18n "loading"}}</span>
                            {{else if this.voters}}
                              <ul>{{#each
                                  this.voters.items key="username"
                                  as |voter|
                                }}
                                  <li>{{dAvatar voter imageSize="small"}}<span
                                    >{{voter.username}}</span>
                                    <small>{{i18n
                                        (if
                                          (eq voter.value 1)
                                          "vsl.vote_up"
                                          "vsl.vote_down"
                                        )
                                      }}</small>
                                  </li>
                                {{/each}}</ul>
                              <VslPagination
                                @data={{this.voters}}
                                @change={{this.loadVoters}}
                              />
                            {{/if}}
                          </div>
                        </:content>
                      </DMenu>
                    {{else}}<span
                        class="post-voting-post__toggle-voters"
                      >0</span>{{/if}}
                  {{/if}}
                {{/each}}
              {{/if}}
            </div>
            {{dAvatar this.person imageSize="large"}}
            <LinkTo
              @route="user.summary"
              @model={{this.person.username}}
              {{on "click" @closeModal}}
            >
              <strong>{{or this.person.name this.person.username}}</strong>
              {{#if this.person.name}}<small
                >@{{this.person.username}}</small>{{/if}}
            </LinkTo>
          </header>
          {{#if this.error}}
            <p class="vsl-error" role="alert">{{this.error}}</p>
            <DButton
              class="btn-default"
              @label="vsl.reload"
              @action={{this.firstPage}}
            />
          {{/if}}
          {{#if this.data}}
            <dl class="vsl-contribution-stats">
              <div><dt>{{i18n "vsl.contributions"}}</dt><dd
                >{{this.data.edits}}</dd></div>
              <div><dt>{{i18n "vsl.contributed_keys"}}</dt><dd
                >{{this.data.keys}}</dd></div>
              <div><dt>{{i18n "vsl.contributed_projects"}}</dt><dd
                >{{this.data.projects.total_results}}</dd></div>
            </dl>
            <p class="vsl-muted">{{i18n "vsl.last_contribution"}}
              <time datetime={{this.data.last_edit}}>{{displayDate
                  this.data.last_edit
                }}</time></p>
            <h3>{{i18n "vsl.ai_contribution"}}</h3>
            {{#let this.data.translation as |stats|}}
              {{#if stats.known}}
                <p class="vsl-ai-share"><strong>{{this.aiShare}}</strong>
                  {{i18n
                    "vsl.ai_share"
                    assisted=stats.assisted
                    known=stats.known
                  }}
                </p>
              {{else}}<p class="vsl-muted">{{i18n
                    "vsl.ai_no_sample"
                  }}</p>{{/if}}
              <dl class="vsl-action-counts">
                <div><dt>{{i18n "vsl.ai_batch_writes"}}</dt><dd
                  >{{stats.batch}}</dd></div>
                <div><dt>{{i18n "vsl.ai_direct_writes"}}</dt><dd
                  >{{stats.direct}}</dd></div>
                <div><dt>{{i18n "vsl.ai_revised_writes"}}</dt><dd
                  >{{stats.revised}}</dd></div>
                <div><dt>{{i18n "vsl.ai_unlinked_writes"}}</dt><dd
                  >{{stats.unlinked}}</dd></div>
                <div><dt>{{i18n "vsl.unlinked_proofreads"}}</dt><dd
                  >{{stats.unlinked_proofreads}}</dd></div>
                {{#if stats.unknown}}<div><dt>{{i18n
                        "vsl.ai_unknown_writes"
                      }}</dt><dd>{{stats.unknown}}</dd></div>{{/if}}
                <div><dt>{{i18n "vsl.ai_requests"}}</dt><dd
                  >{{stats.suggestions}}</dd></div>
                <div><dt>{{i18n "vsl.ai_proofreads"}}</dt><dd
                  >{{stats.ai_proofreads}}</dd></div>
                <div><dt>{{i18n "vsl.confirmations"}}</dt><dd
                  >{{stats.confirmations}}</dd></div>
                <div><dt>{{i18n "vsl.edited_confirmations"}}</dt><dd
                  >{{stats.confirmations_with_edits}}</dd></div>
              </dl>
            {{/let}}
            <h3>{{i18n "vsl.contribution_types"}}</h3>
            <dl class="vsl-action-counts">{{#each
                this.revisionCounts
                as |item|
              }}
                <div><dt>{{item.label}}</dt><dd>{{item.count}}</dd></div>
              {{/each}}</dl>
            <h3>{{i18n "vsl.contributed_projects"}}</h3>
            <ul class="vsl-contributed-projects">{{#each
                this.data.projects.items key="project_id"
                as |project|
              }}
                <li><LinkTo
                    @route="l10n-project"
                    @model={{project.project_id}}
                    {{on "click" @closeModal}}
                  >{{project.mod_name}}{{#if project.version}} · {{project.version}}{{/if}}</LinkTo>
                  <span>{{i18n
                      "vsl.project_contributions"
                      keys=project.keys
                      edits=project.edits
                    }}</span>
                </li>
              {{/each}}</ul>
            <VslPagination
              @data={{this.data.projects}}
              @change={{this.loadPage}}
            />
          {{else if this.busy}}<p role="status">{{i18n "loading"}}</p>{{/if}}
        </section>
      </:body>
    </DModal>
  </template>
}
