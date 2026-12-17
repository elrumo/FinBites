import type { RouteLocationNormalized } from 'vue-router'

// Page changes morph (main.css, «Morph»): the movement or payee being opened, or come back from, carries the same
// view-transition-names on its row and on its page, so its picture, name and amount move into place. A row is marked
// `morph-on` when it is `useMorph()` ('txn:<id>' or 'payee:<key>'); the detail pages always are. One row per page and
// kind: a name used twice on a page cancels the animation. Set before every navigation (plugins/morph.client.ts).
export const useMorph = () => useState('morph', () => '')
export const morphOf = (r: RouteLocationNormalized) =>
  r.name === 'movimiento-id' ? `txn:${r.params.id}` : r.name === 'comercio-key' ? `payee:${r.params.key}` : ''
