// Optional Codeo configuration for the original PCL 0.4.4 provider names.
// Only use catalog effort metadata. Never read credential or identity files.
function codeoVariants(models) {
  const provider = Object.create(null)
  const allowed = new Set(['none','minimal','low','medium','high','xhigh','max'])
  if (!Array.isArray(models) || models.length > 2048) return
  for (const m of models) {
    const id = m?.id
    const levels = m?.capabilities?.reasoning_efforts
    if (typeof id !== 'string' || !/^[a-zA-Z0-9][a-zA-Z0-9._/-]{0,159}$/.test(id)
        || /(?:^|\/)(?:__proto__|constructor|prototype|\.{1,2})(?:$|\/)/i.test(id)
        || !Array.isArray(levels) || levels.length > 32) continue
    const key = id.toLowerCase()
    const sdk = key.includes('claude') || key.startsWith('phana') ||
      key === 'phanthy-pro' || key === 'phanthy-ultra' ? 'anthropic'
      : key.startsWith('gpt') || key.startsWith('phano') ? 'openai' : 'compatible'
    const variants = Object.create(null)
    for (const k of levels) {
      if (!allowed.has(k)) continue
      variants[k] = sdk === 'anthropic' ? {thinking:{type:'adaptive'},effort:k}
        : sdk === 'openai' ? {reasoningEffort:k,reasoningSummary:'auto',include:['reasoning.encrypted_content']}
        : {reasoningEffort:k}
    }
    if (!Object.keys(variants).length) continue
    const target = provider['phanthy_launcher_'+sdk] ??= {models:Object.create(null)}
    target.models[id] = {variants}
  }
  return Object.keys(provider).length ? {provider} : undefined
}

function catalogOptions(file) {
  const fs = require('node:fs')
  const info = fs.lstatSync(file)
  if (!info.isFile() || info.size > 4*1024*1024) return
  const parsed = JSON.parse(fs.readFileSync(file,'utf8'))
  return codeoVariants(parsed?.catalog?.models)
}
module.exports = {codeoVariants,catalogOptions}

