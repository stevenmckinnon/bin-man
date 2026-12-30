/** The time on the street: the visitor's own, unless the address has ?hour=21 (handy for checking the sky). */
export function clock(search, now = new Date()) {
  const forced = /[?&]hour=(1?\d|2[0-3])(&|$)/.exec(search);
  return forced ? { hour: +forced[1], minute: 30 } : { hour: now.getHours(), minute: now.getMinutes() };
}
