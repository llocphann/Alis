// Background WorkerScript for parsing & sorting multi-thousand-file wallpaper
// scan results off the GUI thread so Wallpaper / Edit Stage cold open never stalls.
WorkerScript.onMessage = function(msg) {
    const reqId = Number(msg.reqId ?? 0)
    const rawOutput = String(msg.rawOutput ?? "")
    const separator = String(msg.separator ?? "\n")
    const prefix = String(msg.prefix ?? "")
    const staticItems = []
    const animatedItems = []
    const staticIndexMap = {}
    const animatedIndexMap = {}

    const records = rawOutput.length > 0 ? rawOutput.split(separator) : []
    const seen = Object.create(null)
    const videoExts = { ".mp4": true, ".webm": true, ".mkv": true, ".avi": true, ".mov": true }

    for (let i = 0; i < records.length; ++i) {
        const record = records[i]
        const path = separator === "\n" ? record.trim() : record
        if (!path || seen[path])
            continue
        seen[path] = true
        const dotIdx = path.lastIndexOf(".")
        const ext = dotIdx >= 0 ? path.slice(dotIdx).toLowerCase() : ""
        const isVideo = Boolean(videoExts[ext])
        const isGif = ext === ".gif"
        const slashIdx = path.lastIndexOf("/")
        const name = slashIdx >= 0 ? path.slice(slashIdx + 1) : path
        const relativePath = (prefix.length > 0 && path.startsWith(prefix)) ? path.slice(prefix.length) : path
        const kind = isVideo ? "video" : isGif ? "gif" : "static"
        const entry = {
            path: path,
            name: name,
            relativePath: relativePath,
            kind: kind,
            searchKey: (relativePath + " " + name + " " + kind).toLowerCase()
        }
        if (isVideo || isGif)
            animatedItems.push(entry)
        else
            staticItems.push(entry)
    }

    function sortEntries(items) {
        const paired = new Array(items.length)
        for (let i = 0; i < items.length; ++i) {
            const rel = items[i].relativePath
            paired[i] = { key: rel.toLowerCase(), rel: rel, entry: items[i] }
        }
        paired.sort(function(left, right) {
            return left.key < right.key ? -1 : (left.key > right.key ? 1 : (left.rel < right.rel ? -1 : (left.rel > right.rel ? 1 : 0)))
        })
        for (let i = 0; i < paired.length; ++i)
            items[i] = paired[i].entry
    }

    sortEntries(staticItems)
    sortEntries(animatedItems)

    const orderedPaths = new Array(staticItems.length + animatedItems.length)
    let k = 0
    for (let i = 0; i < staticItems.length; ++i) {
        const p = staticItems[i].path.replace(/\/{2,}/g, "/").replace(/\/+$/, "")
        if (p && staticIndexMap[p] === undefined)
            staticIndexMap[p] = i
        orderedPaths[k++] = staticItems[i].path
    }
    for (let i = 0; i < animatedItems.length; ++i) {
        const p = animatedItems[i].path.replace(/\/{2,}/g, "/").replace(/\/+$/, "")
        if (p && animatedIndexMap[p] === undefined)
            animatedIndexMap[p] = i
        orderedPaths[k++] = animatedItems[i].path
    }

    WorkerScript.sendMessage({
        reqId: reqId,
        staticEntries: staticItems,
        animatedEntries: animatedItems,
        staticIndexMap: staticIndexMap,
        animatedIndexMap: animatedIndexMap,
        orderedPaths: orderedPaths
    })
}
