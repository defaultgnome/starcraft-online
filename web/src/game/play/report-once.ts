// A soft limit says so the first time it is reached, and then keeps quiet.
export function reportOnce(message: string): () => void {
  let told = false;
  return () => {
    if (told) return;
    told = true;
    console.warn(message);
  };
}
