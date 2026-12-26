// Keep the existing UTF-16 budget without splitting a surrogate pair.
export function textPrefix(text, limit) {
  if (limit >= text.length) return text
  if (limit <= 0) return ''
  const last = text.charCodeAt(limit - 1)
  return text.slice(0, last >= 0xd800 && last <= 0xdbff ? limit - 1 : limit)
}

// Match the string iterator's code point semantics without an array of strings.
export function codePointCount(text) {
  if (!/[\uD800-\uDBFF]/.test(text)) return text.length
  let count = 0
  for (let i = 0; i < text.length; count++) i += text.codePointAt(i) > 0xffff ? 2 : 1
  return count
}

export function pointPrefix(text, limit) {
  let end = 0
  while (end < text.length && limit-- > 0) end += text.codePointAt(end) > 0xffff ? 2 : 1
  return text.slice(0, end)
}

export function previewText(text, limit = 2400) {
  if (typeof text !== 'string') return ''
  return text.length > limit ? textPrefix(text,limit) + '\n…（预览已截断）' : text
}
