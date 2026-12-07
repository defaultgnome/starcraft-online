export function GroupHead(props: { label: string; count: number }) {
  return (
    <h3 class="cap t1 flex flex-none justify-between px-0.5 pt-1.5 pb-0.5">
      {props.label} <span class="tl">{props.count}</span>
    </h3>
  );
}
