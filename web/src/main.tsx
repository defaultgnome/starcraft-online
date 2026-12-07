import { render } from "@solidjs/web";
import { QueryClient, QueryClientProvider } from "@tanstack/solid-query";
import { Loading } from "solid-js";
import { Spinner } from "./ui/states";
import "./styles/index.css";
import { Router } from "./router";
// Applies the stored faction before the first page renders.
import "./theme";

const query_client = new QueryClient();
const root = document.getElementById("root");
if (root === null) throw new Error("index.html has no #root element");

render(
  () => (
    <QueryClientProvider client={query_client}>
      <Router>{(props) => <Loading fallback={<Spinner />}>{props.children}</Loading>}</Router>
    </QueryClientProvider>
  ),
  root,
);
