// Keep the existing UTF-16 budget without splitting a surrogate pair.
export function textPrefix(text, limit) {
  if (limit >= text.length) return text
  if (limit <= 0) return ''
  const last = text.charCodeAt(limit - 1)
  return text.slice(0, last >= 0xd800 && last <= 0xdbff ? limit - 1 : limit)
}
