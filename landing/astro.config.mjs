import { defineConfig } from 'astro/config';
import tailwind from '@astrojs/tailwind';

export default defineConfig({
  site: 'https://rindemas.cesarluis.com',
  integrations: [tailwind()],
});
