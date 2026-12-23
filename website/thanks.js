;(function () {
  // After the checkout, Dodo Payments sends people here with their key in the address:
  // /thanks?status=succeeded&license_key=... (or /unlock, when they started from inside Tarn).
  // The key is kept in this browser, so the page still works when they come back to it.
  var q = new URLSearchParams(location.search)
  var fromApp = location.pathname.indexOf('/unlock') === 0
  var status = q.get('status')
  var fresh = (q.get('license_key') || '').split(',')[0].trim()
  var el = function (id) { return document.getElementById(id) }
  var key = fresh
  try {
    if (fresh) localStorage.setItem('tarn-key', fresh)
    else if (!status) key = localStorage.getItem('tarn-key') || ''
  } catch (e) {}
  // Out of the address bar and the history: the key and the email address are private.
  if (location.search) history.replaceState(null, '', location.pathname)

  if (key) {
    var link = 'tarn://activate?key=' + encodeURIComponent(key)
    el('paid').hidden = false
    el('other').hidden = true
    el('key').textContent = key
    el('unlock').href = link
    var ua = navigator.userAgent
    var isMac = /Macintosh/.test(ua) && !('ontouchend' in document && navigator.maxTouchPoints > 1)
    if (!isMac) {
      // Bought on a phone: nothing to download or unlock here.
      el('steps').hidden = true
      el('unlock').hidden = true
      el('elsewhere').hidden = false
      el('about').textContent = 'It is in your email too.'
    } else if (fromApp) {
      // Tarn is already on this Mac, waiting.
      el('steps').hidden = true
      el('back').hidden = false
      location.href = link
    } else if (fresh) {
      location.href = el('again').href
    }
  } else if (status && status !== 'succeeded') {
    var waiting = status === 'processing' || status.indexOf('requires_') === 0
    el('title').textContent = waiting ? 'Your payment is being confirmed' : 'The payment didn’t go through'
    el('text').textContent = waiting
      ? 'Your key arrives by email as soon as it is. Then paste it into Tarn.'
      : 'Go back and try again, or use another card.'
  } else if (status) {
    el('title').textContent = 'Thank you'
    el('text').textContent = 'Your key is on its way by email. Paste it into Tarn when it arrives.'
  }
})()
