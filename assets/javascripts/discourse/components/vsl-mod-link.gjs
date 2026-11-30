import dIcon from "discourse/ui-kit/helpers/d-icon";
import { i18n } from "discourse-i18n";

export default <template>
  {{#if @project.metadata.official_url}}
    <a
      class="vsl-mod-link"
      href={{@project.metadata.official_url}}
      target="_blank"
      rel="noopener noreferrer"
    >
      {{i18n "vsl.official"}}
      {{dIcon "arrow-up-right-from-square"}}
    </a>
  {{/if}}
</template>
