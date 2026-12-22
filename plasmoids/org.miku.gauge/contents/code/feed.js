.pragma library
// One shared data feed for every Miku Gauge in the Plasma shell.
//
// ".pragma library" makes this file a single instance per QML engine, and all widgets in
// plasmashell share one engine. So however many gauges there are (desktop + panel), at most
// one /state request is in flight at a time; its answer is handed to every gauge.
// Each gauge's Timer calls tick(); the feed fetches only when the newest data is older than
// the fastest interval any gauge asked for.

var API = "http://127.0.0.1:47811"
var listeners = []          // { id, cb, interval }
var nextId = 1
var busy = false
var lastStart = 0
var latest = null

function subscribe(cb, interval) {
    var id = nextId++
    listeners.push({ id: id, cb: cb, interval: interval })
    if (latest !== null) cb(latest, true)
    return id
}

function unsubscribe(id) {
    listeners = listeners.filter(function (l) { return l.id !== id })
}

function setInterval(id, interval) {
    for (var i = 0; i < listeners.length; i++) if (listeners[i].id === id) listeners[i].interval = interval
}

function fastest() {
    var m = 1e9
    for (var i = 0; i < listeners.length; i++) m = Math.min(m, listeners[i].interval)
    return m
}

function publish(data, ok) {
    for (var i = 0; i < listeners.length; i++) {
        try { listeners[i].cb(data, ok) } catch (e) {}
    }
}

function tick() {
    var now = Date.now()
    // 0.75: tolerate timer jitter so two gauges ticking a few ms apart still share one fetch
    if (busy || now - lastStart < fastest() * 0.75) return
    busy = true
    lastStart = now
    var x = new XMLHttpRequest()
    x.onreadystatechange = function () {
        if (x.readyState !== XMLHttpRequest.DONE) return
        busy = false
        if (x.status !== 200) { publish(null, false); return }
        try { latest = JSON.parse(x.responseText); publish(latest, true) } catch (e) { publish(null, false) }
    }
    x.open("GET", API + "/state")
    x.send()
}

// Pump commands stay per widget: send now, then refresh everyone right away.
function post(path) {
    var x = new XMLHttpRequest()
    x.onreadystatechange = function () { if (x.readyState === XMLHttpRequest.DONE) { lastStart = 0; tick() } }
    x.open("POST", API + path)
    x.setRequestHeader("X-Miku", "1")      // the service refuses changes without it (keeps web pages out)
    x.send()
}
