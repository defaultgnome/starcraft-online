import { isPhone } from "../../media";
import { paths } from "../../router";
import { Tabs } from "../../ui/Tabs";

export function PlayTabs() {
  return (
    <div class="max-md:w-full">
      <Tabs
        items={[
          { label: isPhone() ? "Find match" : "Find a match", href: paths.play() },
          { label: "Open a table", href: paths.play.table() },
        ]}
      />
    </div>
  );
}
