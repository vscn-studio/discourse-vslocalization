import Component from "@glimmer/component";
import { tracked } from "@glimmer/tracking";
import { fn } from "@ember/helper";
import { on } from "@ember/modifier";
import { action } from "@ember/object";
import didInsert from "@ember/render-modifiers/modifiers/did-insert";
import { schedule } from "@ember/runloop";
import { ajax } from "discourse/lib/ajax";
import { extractError } from "discourse/lib/ajax-error";
import getURL from "discourse/lib/get-url";
import { eq, or } from "discourse/truth-helpers";
import DButton from "discourse/ui-kit/d-button";
import DModal from "discourse/ui-kit/d-modal";
import dIcon from "discourse/ui-kit/helpers/d-icon";
import { i18n } from "discourse-i18n";

export default class VslGithubPr extends Component {
  @tracked settings;
  @tracked step = 1;
  @tracked busy = false;
  @tracked error;
  @tracked owner = "";
  @tracked repository = "";
  @tracked directory = "";
  @tracked version = "";
  @tracked authors = "";
  @tracked fork;
  @tracked preview;
  @tracked result;

  accountUrl = getURL("/my/preferences/account");
  steps = ["account", "target", "preview", "github"];

  get url() {
    return "/l10n/" + this.args.model.project.id + "/github-pr";
  }

  get baseGame() {
    return this.args.model.project.mod_id === "game";
  }

  get prerequisite() {
    if (!this.settings.login_enabled) {
      return "vsl.pr.login_disabled";
    }
    if (!this.settings.linked) {
      return "vsl.pr.link_account";
    }
    if (!this.settings.app_ready) {
      return "vsl.pr.setup";
    }
    if (this.args.model.project.target_language !== "zh-cn") {
      return "vsl.pr.language";
    }
  }

  get forkUrl() {
    return "https://github.com/" + this.settings.upstream + "/fork";
  }

  get stepLabels() {
    return this.steps.map((name, index) => ({
      label: i18n("vsl.pr." + name),
      number: index + 1,
      current: index + 1 === this.step,
    }));
  }

  @action
  open() {
    schedule("afterRender", this, this.load);
  }

  @action
  async load() {
    if (this.busy || this.isDestroying || this.isDestroyed) {
      return;
    }
    this.busy = true;
    this.error = null;
    try {
      this.settings = await ajax(this.url + ".json");
      this.owner = this.settings.owner || "";
      this.repository = this.settings.repository;
      this.directory = this.settings.directory;
      this.version = this.settings.version || "";
    } catch (error) {
      this.error = extractError(error);
    } finally {
      this.busy = false;
    }
  }

  @action
  edit(field, event) {
    this[field] = event.target.value;
  }

  @action
  back() {
    this.error = null;
    this.step--;
  }

  @action
  async advance(event) {
    event.preventDefault();
    if (this.busy || this.prerequisite) {
      return;
    }
    this.busy = true;
    this.error = null;
    const data = {
      owner: this.owner.trim(),
      repository: this.repository.trim(),
    };
    try {
      if (this.step === 1) {
        const verified = await ajax(this.url + "/verify.json", {
          type: "POST",
          data,
        });
        this.fork = verified.fork;
      } else {
        Object.assign(data, {
          directory: this.directory.trim(),
          version: this.version.trim(),
          authors: this.authors.trim(),
        });
        if (this.step === 2) {
          this.preview = await ajax(this.url + "/preview.json", {
            type: "POST",
            data,
          });
        } else if (this.step === 3 && this.preview.files.length) {
          this.result = await ajax(this.url + "/publish.json", {
            type: "POST",
            data: { ...data, digest: this.preview.digest },
          });
        } else {
          return;
        }
      }
      this.step++;
    } catch (error) {
      const code = error.jqXHR?.responseJSON?.code;
      if (code === "stale" || code === "unchanged") {
        this.step = 2;
      }
      this.error = extractError(error);
    } finally {
      this.busy = false;
    }
  }

  <template>
    <DModal @title={{i18n "vsl.push"}} @closeModal={{@closeModal}}>
      <:body>
        <div class="vsl-pr" {{didInsert this.open}}>
          <ol class="vsl-pr-steps">
            {{#each this.stepLabels as |stage|}}
              <li aria-current={{if stage.current "step"}}>{{stage.number}}.
                {{stage.label}}</li>
            {{/each}}
          </ol>
          {{#if this.settings}}
            {{#if this.prerequisite}}
              <p role="status">{{i18n this.prerequisite}}</p>
              {{#if this.settings.login_enabled}}{{#unless
                  this.settings.linked
                }}
                  <a
                    href={{this.accountUrl}}
                    target="_blank"
                    rel="noopener noreferrer"
                  >{{i18n "vsl.pr.account_preferences"}}</a>
                {{/unless}}{{/if}}
            {{else}}
              <form
                id="vsl-pr-form"
                class="vsl-form"
                {{on "submit" this.advance}}
              >
                {{#if (eq this.step 1)}}
                  <div class="vsl-pr-fields">
                    <label><span>{{i18n "vsl.pr.owner"}}</span><input
                        class="form-kit__control-input"
                        required
                        maxlength="39"
                        name="owner"
                        value={{this.owner}}
                        disabled={{this.busy}}
                        {{on "input" (fn this.edit "owner")}}
                      /></label>
                    <label><span>{{i18n "vsl.pr.repository"}}</span><input
                        class="form-kit__control-input"
                        required
                        maxlength="100"
                        name="repository"
                        value={{this.repository}}
                        disabled={{this.busy}}
                        {{on "input" (fn this.edit "repository")}}
                      /></label>
                  </div>
                  <div class="vsl-pr-links">
                    <a
                      href={{this.forkUrl}}
                      target="_blank"
                      rel="noopener noreferrer"
                    >{{i18n "vsl.pr.create_fork"}}
                      {{dIcon "arrow-up-right-from-square"}}</a>
                    <a
                      href={{this.settings.install_url}}
                      target="_blank"
                      rel="noopener noreferrer"
                    >{{i18n "vsl.pr.install"}}
                      {{dIcon "arrow-up-right-from-square"}}</a>
                  </div>
                {{else if (eq this.step 2)}}
                  <p class="vsl-pr-destination"><strong>{{i18n
                        "vsl.pr.commit_to"
                      }}</strong>
                    <code>{{this.fork}}</code></p>
                  <div class="vsl-pr-fields">
                    {{#unless this.baseGame}}
                      <label><span>{{i18n "vsl.pr.directory"}}</span><input
                          class="form-kit__control-input"
                          required
                          maxlength="100"
                          name="directory"
                          value={{this.directory}}
                          disabled={{this.busy}}
                          {{on "input" (fn this.edit "directory")}}
                        /></label>
                    {{/unless}}
                    <label><span>{{i18n
                          (if this.baseGame "vsl.pr.game_version" "vsl.pr.version")
                        }}</span><input
                        class="form-kit__control-input"
                        required
                        maxlength="100"
                        name="version"
                        value={{this.version}}
                         readonly
                        {{on "input" (fn this.edit "version")}}
                      /></label>
                  </div>
                  <label><span>{{i18n "vsl.pr.authors"}}</span><textarea
                      class="form-kit__control-textarea"
                      maxlength="500"
                      name="authors"
                      rows="3"
                      value={{this.authors}}
                      disabled={{this.busy}}
                      {{on "input" (fn this.edit "authors")}}
                    ></textarea></label>
                {{else if (eq this.step 3)}}
                  <div class="vsl-pr-fields">
                    <p class="vsl-pr-destination"><strong>{{i18n
                          "vsl.pr.commit_to"
                        }}</strong><code>{{this.fork}}</code></p>
                    <p class="vsl-pr-destination"><strong>{{i18n
                          "vsl.pr.into"
                        }}</strong><code>{{this.settings.upstream}}</code><code
                      >{{this.settings.base}}</code></p>
                  </div>
                  {{#if this.preview.files.length}}
                    <p>{{i18n
                        "vsl.pr.summary"
                        keys=this.preview.confirmed
                        files=this.preview.files.length
                      }}</p>
                    <ul class="vsl-pr-files">
                      {{#each this.preview.files as |file|}}
                        <li><code>{{file.path}}</code><span>{{i18n
                              "vsl.pr.changes"
                              count=file.changed
                            }}</span></li>
                      {{/each}}
                    </ul>
                  {{else}}<p role="status">{{i18n
                        "vsl.pr.unchanged"
                      }}</p>{{/if}}
                {{else}}
                  <p>{{i18n "vsl.pr.ready"}}</p>
                  <p class="vsl-pr-destination"><strong>{{i18n
                        "vsl.pr.commit_to"
                      }}</strong>
                    <code>{{this.fork}}</code><code
                    >{{this.result.branch}}</code></p>
                {{/if}}
              </form>
            {{/if}}
          {{else if this.busy}}<p role="status">{{i18n "loading"}}</p>{{/if}}
          {{#if this.error}}<p
              class="vsl-error"
              role="alert"
            >{{this.error}}</p>{{/if}}
        </div>
      </:body>
      <:footer>
        {{#if this.settings}}
          {{#if this.prerequisite}}
            <DButton
              class="btn-default"
              @icon="rotate-left"
              @label="vsl.reload"
              @action={{this.load}}
              @disabled={{this.busy}}
            />
          {{else if (eq this.step 4)}}
            <a
              class="btn btn-primary"
              href={{this.result.compare_url}}
              target="_blank"
              rel="noopener noreferrer"
            >{{dIcon "arrow-up-right-from-square"}}
              {{i18n "vsl.pr.open_pr"}}</a>
          {{else}}
            {{#unless (eq this.step 1)}}<DButton
                class="btn-default"
                @icon="chevron-left"
                @label="vsl.pr.back"
                @action={{this.back}}
                @disabled={{this.busy}}
              />{{/unless}}
            <DButton
              class="btn-primary"
              @form="vsl-pr-form"
              @type="submit"
              @label={{if
                (eq this.step 1)
                "vsl.pr.verify"
                (if (eq this.step 2) "vsl.pr.preview_files" "vsl.pr.publish")
              }}
              @icon={{if (eq this.step 3) "cloud-arrow-up" "chevron-right"}}
              @isLoading={{this.busy}}
              @disabled={{or
                this.busy
                (if (eq this.step 3) (unless this.preview.files.length true))
              }}
            />
          {{/if}}
        {{else if this.error}}
          <DButton
            class="btn-default"
            @icon="rotate-left"
            @label="vsl.reload"
            @action={{this.load}}
          />
        {{/if}}
      </:footer>
    </DModal>
  </template>
}
