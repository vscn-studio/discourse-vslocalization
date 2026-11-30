import { on } from "@ember/modifier";
import { LinkTo } from "@ember/routing";
import DModal from "discourse/ui-kit/d-modal";
import { i18n } from "discourse-i18n";
import { displayDate } from "../../lib/vsl-format";
import VslModCover from "../vsl-mod-cover";
import VslModLink from "../vsl-mod-link";
import VslProgress from "../vsl-progress";

export default <template>
  <DModal @title={{@model.name}} @closeModal={{@closeModal}}>
    <:body>
      <div class="vsl-details">
        <div class="vsl-details-heading">
          <VslModCover @project={{@model}} />
          <div>
            {{#if @model.metadata.description}}<p
              >{{@model.metadata.description}}</p>{{/if}}
            <VslModLink @project={{@model}} />
          </div>
        </div>
        <VslProgress @project={{@model}} />
        <dl>
          <dt>{{i18n "vsl.mod_id"}}</dt><dd><code>{{@model.mod_id}}</code></dd>
          {{#if @model.metadata.author}}<dt>{{i18n "vsl.author"}}</dt><dd
            >{{@model.metadata.author}}</dd>{{/if}}
          {{#if @model.metadata.release}}<dt>{{i18n "vsl.release"}}</dt><dd
            >{{@model.metadata.release}}</dd>{{/if}}
          {{#if @model.metadata.game_versions.length}}<dt>{{i18n
                "vsl.game_versions"
              }}</dt><dd>{{#each
                @model.metadata.game_versions
                as |version|
              }}<span>{{version}} </span>{{/each}}</dd>{{/if}}
          <dt>{{i18n "vsl.languages"}}</dt><dd>{{@model.source_language}}
            →
            {{@model.target_language}}</dd>
          <dt>{{i18n "vsl.total_keys"}}</dt><dd>{{@model.total}}</dd>
          <dt>{{i18n "vsl.translated"}}</dt><dd>{{@model.translated}}</dd>
          <dt>{{i18n "vsl.confirmed"}}</dt><dd>{{@model.confirmed}}</dd>
          {{#if @model.creator}}<dt>{{i18n "vsl.creator"}}</dt><dd
            >{{@model.creator}}</dd>{{/if}}
          <dt>{{i18n "vsl.updated_at"}}</dt><dd>{{displayDate
              @model.updated_at
            }}</dd>
        </dl>
      </div>
    </:body>
    <:footer>
      <LinkTo
        class="btn btn-primary"
        @route="l10n-project"
        @model={{@model.id}}
        {{on "click" @closeModal}}
      >{{i18n "vsl.join"}}</LinkTo>
      <a
        href="https://github.com/vscn-studio/discourse-vslocalization"
        target="_blank"
        rel="noopener noreferrer"
      >{{i18n "vsl.plugin_repository"}}</a>
    </:footer>
  </DModal>
</template>
