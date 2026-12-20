/**
 * Tailwind config for the SwiftBot landing page (Website/public/index.html).
 * Brand palette is borrowed from the SwiftBot app Web UI (Apple blue + Discord
 * blurple + cyan) so the marketing site matches the product.
 *
 * Rebuild the static stylesheet (from the repo root) after editing index.html classes:
 *   npx --yes tailwindcss@3.4.19 -c Website/tailwind.config.js \
 *     -i Website/styles/tailwind.src.css \
 *     -o Website/public/assets/css/tailwind.css --minify
 */
module.exports = {
  darkMode: 'class',
  content: {
    relative: true,
    files: ['./public/index.html', './public/help/**/*.html'],
  },
  // Preserve utilities shipped by the previous site while rebuilding from current HTML.
  safelist: [
    'container', 'visible', 'right-0', 'top-1/3', 'mb-5', 'border-brand-cyan/20',
    'bg-slate-800/10', 'font-display', 'leading-tight', 'opacity-100', 'filter',
    'duration-300', 'dark:bg-white/10', 'md:p-10', 'md:text-3xl', 'md:text-base',
  ],
  // The tour uses the HTML hidden attribute, covered by Preflight.
  blocklist: ['hidden'],
  theme: {
    extend: {
      colors: {
        brand: {
          dark: '#090514',
          purple: '#5865f2',   // Discord blurple (primary accent)
          violet: '#237cff',   // Web UI blue
          cyan: '#64d2ff',     // Web UI cyan
          magenta: '#45b4ff',  // bright blue accent
          accent: '#64d2ff',
          border: 'rgba(255, 255, 255, 0.08)'
        }
      },
      // The published footer uses this older colour despite its literal class name.
      backgroundColor: { '[#0a0c14]/80': 'rgba(9, 5, 20, 0.8)' },
      fontFamily: {
        sans: ['-apple-system', 'BlinkMacSystemFont', 'SF Pro Text', 'Segoe UI', 'Roboto', 'Helvetica Neue', 'Arial', 'sans-serif'],
        display: ['-apple-system', 'BlinkMacSystemFont', 'SF Pro Display', 'Segoe UI', 'Roboto', 'Helvetica Neue', 'Arial', 'sans-serif'],
      }
    }
  }
}
