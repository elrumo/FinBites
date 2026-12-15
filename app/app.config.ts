// The look of Nuxt UI's components across the app. Colours follow ui-ux-pro-max's personal-finance profile:
// trust blue to act, emerald for money kept, red for losses, slate greys (shades tuned in assets/css/main.css).
const overlay = 'bg-slate-950/40 dark:bg-slate-950/70 backdrop-blur-[2px]'

export default defineAppConfig({
  ui: {
    colors: { primary: 'blue', secondary: 'violet', success: 'emerald', error: 'red', neutral: 'slate' },
    // Cards sit in the dashboard panel's flex column: never let them be squeezed.
    card: {
      slots: { root: 'shrink-0 rounded-xl', header: 'px-5 py-4 sm:px-6', body: 'p-5 sm:p-6', footer: 'px-5 py-4 sm:px-6' },
      variants: { variant: { outline: { root: 'shadow-(--app-card-shadow)' } } }
    },
    // A light press on touch, without moving anything for those who asked for less motion.
    button: { slots: { base: 'transition-[color,background-color,border-color,box-shadow,scale] duration-150 motion-safe:active:scale-[0.97]' } },
    badge: { slots: { base: 'rounded-full' } },
    tabs: { slots: { list: 'rounded-lg', indicator: 'rounded-md shadow-xs' } },
    table: { slots: { th: 'py-3 text-xs font-medium text-muted', td: 'py-3.5', tfoot: 'bg-elevated/40' } },
    // The canvas behind every page; cards are white on it. Phones keep room for the tab bar under the last card.
    dashboardPanel: {
      slots: {
        root: 'bg-(--app-canvas)',
        body: 'gap-5 sm:gap-6 p-4 sm:p-6 lg:px-8 lg:py-7 max-lg:pb-[calc(var(--tabbar)+1.5rem)] max-lg:scroll-pb-[calc(var(--tabbar)+1rem)]'
      }
    },
    // On phones the navbar sits under the status bar (viewport-fit=cover), so it pads itself by the safe area.
    dashboardNavbar: {
      slots: {
        root: 'h-auto min-h-(--ui-header-height) max-lg:min-h-[calc(3.5rem+var(--safe-top))] pt-(--safe-top) px-4 sm:px-6 lg:px-8 bg-(--app-canvas)/85 backdrop-blur-xl',
        title: 'text-base tracking-tight'
      }
    },
    dashboardSidebar: {
      slots: {
        root: 'bg-(--app-canvas)',
        header: 'px-5',
        body: 'gap-1 px-3 py-3',
        footer: 'px-3 py-3 border-t border-default'
      }
    },
    modal: { slots: { overlay, content: 'sm:rounded-xl shadow-(--app-raised-shadow) ring-default', title: 'text-lg tracking-tight', footer: 'gap-2' } },
    slideover: { slots: { overlay, title: 'text-lg tracking-tight' } },
    drawer: { slots: { overlay, title: 'text-lg tracking-tight', handle: '!bg-ink-300 dark:!bg-ink-600' } },
    popover: { slots: { content: 'rounded-lg shadow-(--app-raised-shadow)' } },
    dropdownMenu: { slots: { content: 'rounded-lg shadow-(--app-raised-shadow)', item: 'rounded-md' } },
    toast: { slots: { root: 'rounded-xl shadow-(--app-raised-shadow)' } }
  }
})
