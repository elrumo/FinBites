export default defineAppConfig({
  ui: {
    colors: { primary: 'emerald', secondary: 'violet', neutral: 'slate' },
    // Cards sit in the dashboard panel's flex column: never let them be squeezed.
    card: { slots: { root: 'shrink-0' } }
  }
})
