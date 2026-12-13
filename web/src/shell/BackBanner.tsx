// The strip under the header that leads back to what the player left.
export function BackBanner(props: { notice: string; href: string; action: string }) {
  return (
    <p class="st-ok bg-bg1 border-eok border-b py-2 text-center text-sm">
      {props.notice}{" "}
      <a class="font-semibold underline" href={props.href}>
        {props.action}
      </a>
    </p>
  );
}
