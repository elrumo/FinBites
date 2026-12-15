import { useMediaQuery } from '@vueuse/core'

/** Below Tailwind's `lg`: phones and small tablets get the tab bar, bottom sheets and list rows instead of tables. */
export const useIsMobile = () => useMediaQuery('(max-width: 1023.98px)')
