import { i18n } from "discourse-i18n";

export default <template>
  <div class="vsl-progress">
    <progress
      class="vsl-progress-bar"
      max="100"
      value={{@project.progress}}
      aria-label={{i18n "vsl.progress"}}
      aria-valuetext={{i18n
        "vsl.confirmed_of"
        done=@project.confirmed
        total=@project.total
      }}
    ></progress>
    <span>{{@project.progress}}%</span>
  </div>
</template>
