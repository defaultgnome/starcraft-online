import { Button } from "../../ui/Button";

export function Confirm(props: {
  body: string;
  action: string;
  onCancel: () => void;
  onConfirm: () => void;
}) {
  return (
    <>
      <p class="t1 mb-6">{props.body}</p>
      <div class="flex justify-end gap-3">
        <Button size="small" autofocus onClick={() => props.onCancel()}>
          Cancel
        </Button>
        <Button color="danger" size="small" onClick={() => props.onConfirm()}>
          {props.action}
        </Button>
      </div>
    </>
  );
}
