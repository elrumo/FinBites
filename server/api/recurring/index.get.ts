// The recurring payments (shared/utils/analysis.ts recurringView): those found and those the user marked, what they
// cost a month, the next 90 days', month by month and year by year, and the year's charges for the calendar.
export default defineEventHandler(async event => recurringFor((await requireUser(event)).objectId))
