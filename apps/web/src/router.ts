import { createRouter, createWebHistory } from 'vue-router';
import { layouts } from './layouts/index';
import HomePage from './pages/Home.page.vue';
import DashboardPage from './pages/Dashboard.page.vue';
import NotFound from './pages/404.page.vue';
import { tools } from './tools';
import { config } from './config';
import { routes as demoRoutes } from './ui/demo/demo.routes';

const toolsRoutes = tools.map(({ path, name, component, ...config }) => ({
  path,
  name,
  component,
  meta: { isTool: true, layout: layouts.toolLayout, name, ...config },
}));
const toolsRedirectRoutes = tools
  .filter(({ redirectFrom }) => redirectFrom && redirectFrom.length > 0)
  .flatMap(
    ({ path, redirectFrom }) => redirectFrom?.map(redirectSource => ({ path: redirectSource, redirect: path })) ?? [],
  );

const router = createRouter({
  history: createWebHistory(config.app.baseUrl),
  routes: [
    {
      path: '/',
      name: 'home',
      component: HomePage,
    },
    {
      path: '/dashboard',
      name: 'dashboard',
      component: DashboardPage,
    },
    {
      path: '/about',
      name: 'about',
      component: () => import('./pages/About.vue'),
    },
    {
      path: '/workflows',
      name: 'workflows',
      component: () => import('./pages/Workflows.page.vue'),
    },
    {
      path: '/settings/workflows',
      redirect: '/workflows',
    },
    ...toolsRoutes,
    ...toolsRedirectRoutes,
    ...(config.app.env === 'development' ? demoRoutes : []),
    { path: '/:pathMatch(.*)*', name: 'NotFound', component: NotFound },
  ],
});

export default router;

// Track recent tools (path only) for ToolDock first-usable UX.
router.afterEach((to) => {
  if (to.meta?.isTool && typeof to.path === 'string') {
    // Lazy import store to avoid circular init at module load
    import('./tools/tools.store').then(({ useToolStore }) => {
      try {
        useToolStore().recordRecentTool(to.path);
      }
      catch {
        // Pinia may not be active in some unit contexts
      }
    });
  }
});



// Desktop tray / external navigation bridge
if (typeof window !== 'undefined') {
  (window as any).__TOOLDOCK_ROUTER__ = router;
  window.addEventListener('tooldock:navigate', ((event: CustomEvent<{ path?: string }>) => {
    const path = event.detail?.path;
    if (path) {
      void router.push(path);
    }
  }) as EventListener);
}
