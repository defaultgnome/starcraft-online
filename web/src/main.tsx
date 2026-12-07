import { render } from "@solidjs/web";
import { QueryClientProvider } from "@tanstack/solid-query";
import "./styles/index.css";
import { createQueryClient } from "./data/query-client";
import { Router } from "./router";

// The console stands in until the UI kit's toast is wired.
const query_client = createQueryClient((message) => console.error(message));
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
