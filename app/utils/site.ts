// The public pages' links (welcome.vue, self-hosting.vue, layouts/site.vue).
export const GITHUB_URL = 'https://github.com/elrumo/finance-bites'
// The privacy policy and terms of the service financeBites' author runs (HelpBites, project FinBites). Whoever runs
// another server for other people sets their own: NUXT_PUBLIC_PRIVACY_URL and NUXT_PUBLIC_TERMS_URL.
export const PRIVACY_URL = 'https://helpbites.app/legal/pk_3a053991e0197609803e5b62/privacy'
export const TERMS_URL = 'https://helpbites.app/legal/pk_3a053991e0197609803e5b62/terms'
export const useLegal = () => {
  const c = useRuntimeConfig().public
  return { privacy: c.privacyUrl || PRIVACY_URL, terms: c.termsUrl || TERMS_URL }
}
// FinBites' public TestFlight link: one for iPhone, iPad and Mac.
export const TESTFLIGHT_URL = 'https://testflight.apple.com/join/M3z1NSKz'
