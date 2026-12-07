import { render } from "@solidjs/web";
import { QueryClient, QueryClientProvider } from "@tanstack/solid-query";
import "./styles/index.css";
import { Router } from "./router";

const query_client = new QueryClient();
const root = document.getElementById("root");
if (root === null) throw new Error("index.html has no #root element");

render(
  () => (
    <QueryClientProvider client={query_client}>
      <Router>{(props) => props.children}</Router>
    </QueryClientProvider>
  ),
  root,
);
