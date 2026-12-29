import { defineConfig } from 'astro/config';
import tailwind from '@astrojs/tailwind';
import sitemap from '@astrojs/sitemap';

export default defineConfig({
  site: 'https://rindemas.cesarluis.com',
  integrations: [
    tailwind(),
    sitemap({
      filter: (page) => !page.includes('/panel') && !page.includes('/eliminar-cuenta'),
      serialize(item) {
        if (item.url !== 'https://rindemas.cesarluis.com/' && item.url.endsWith('/')) {
          item.url = item.url.slice(0, -1);
        }
        return item;
      },
    }),
  ],
});
