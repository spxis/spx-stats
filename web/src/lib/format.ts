import { timeFormat, utcFormat } from "d3";

/** A calendar day as the machine-readable key the data and the address use. */
export const isoDay = utcFormat("%Y-%m-%d");
/** Today on the reader's own clock, as a day key (never read it while server-rendering). */
export const localToday = (): string => timeFormat("%Y-%m-%d")(new Date());
export const atUtc = (ymd: string): Date => new Date(`${ymd}T00:00:00Z`);
