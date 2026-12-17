// Which movement or payee morphs on this page change (useMorph): the one being opened, else the one being left. In
// beforeEach, so its row is marked before the view transition takes its picture of the page being left.
export default defineNuxtPlugin(() => {
  const morph = useMorph()
  useRouter().beforeEach((to, from) => { morph.value = morphOf(to) || morphOf(from) })
})
