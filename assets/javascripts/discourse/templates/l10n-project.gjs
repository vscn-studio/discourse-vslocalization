import { array } from "@ember/helper";
import VslWorkspace from "../components/vsl-workspace";

export default <template>
  {{#each (array @controller.model) key="project.id" as |data|}}
    <VslWorkspace @data={{data}} />
  {{/each}}
</template>
