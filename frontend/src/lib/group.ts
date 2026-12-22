/** Si Map.groupBy, por punon edhe në iPhone më të vjetër. */
export function groupBy<T, K>(list: T[], key: (x: T) => K): Map<K, T[]> {
  const m = new Map<K, T[]>()
  for (const x of list) { const k = key(x); m.set(k, [...(m.get(k) ?? []), x]) }
  return m
}
