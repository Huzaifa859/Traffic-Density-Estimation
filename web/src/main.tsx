import { StrictMode, lazy, Suspense, type ComponentType } from "react";
import { createRoot } from "react-dom/client";
import { createBrowserRouter } from "react-router";
import { RouterProvider } from "react-router/dom";
import { QueryClient, QueryClientProvider } from "@tanstack/react-query";
import { Tooltip } from "radix-ui";
import { Toaster } from "sonner";
import "./index.css";
import { ThemeProvider, useTheme } from "@/lib/theme";
import { LiveProvider } from "@/lib/live";
import { AppShell } from "@/components/layout/AppShell";
import { Skeleton } from "@/components/ui/primitives";
import LiveMonitor from "@/pages/LiveMonitor";

const Setup = lazy(() => import("@/pages/Setup"));
const Analysis = lazy(() => import("@/pages/Analysis"));
const Evaluation = lazy(() => import("@/pages/Evaluation"));
const Labels = lazy(() => import("@/pages/Labels"));

const queryClient = new QueryClient({
  defaultOptions: { queries: { refetchOnWindowFocus: false, retry: 1, staleTime: 5_000 } },
});

function PageFallback() {
  return (
    <div className="space-y-4">
      <Skeleton className="h-10 w-72" />
      <Skeleton className="h-80 w-full" />
    </div>
  );
}

const lazyPage = (C: ComponentType) => (
  <Suspense fallback={<PageFallback />}><C /></Suspense>
);

const router = createBrowserRouter([
  {
    path: "/",
    element: <AppShell />,
    children: [
      { index: true, element: <LiveMonitor /> },
      { path: "setup", element: lazyPage(Setup) },
      { path: "analysis", element: lazyPage(Analysis) },
      { path: "evaluation", element: lazyPage(Evaluation) },
      { path: "labels", element: lazyPage(Labels) },
      { path: "*", element: <LiveMonitor /> },
    ],
  },
]);

function ThemedToaster() {
  const { theme } = useTheme();
  return (
    <Toaster theme={theme} position="bottom-right" richColors closeButton
      toastOptions={{ className: "!rounded-xl !border-border-strong !font-sans" }} />
  );
}

createRoot(document.getElementById("root")!).render(
  <StrictMode>
    <ThemeProvider>
      <QueryClientProvider client={queryClient}>
        <LiveProvider>
          <Tooltip.Provider>
            <RouterProvider router={router} />
            <ThemedToaster />
          </Tooltip.Provider>
        </LiveProvider>
      </QueryClientProvider>
    </ThemeProvider>
  </StrictMode>,
);
