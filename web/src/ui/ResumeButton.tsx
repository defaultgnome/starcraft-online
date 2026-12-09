// Opens a table from a saved game: on the History page and on the saved game itself.
import { useNavigate } from "@solidjs/router";
import { useResumeGame } from "../data/mutations";
import { paths } from "../router";
import { Button } from "./Button";

export function ResumeButton(props: { game_id: number }) {
  const resume = useResumeGame();
  const navigate = useNavigate();
  const open = async () => {
    // The query client toasts a refusal.
    const table = await resume.mutate(props.game_id).catch(() => null);
    if (table) navigate(paths.play.table());
  };
  return (
    <Button size="small" class="max-md:!px-3" disabled={resume.isPending} onClick={open}>
      Resume
    </Button>
  );
}
