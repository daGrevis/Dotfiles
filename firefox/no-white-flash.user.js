// ==UserScript==
// @name        No white flash
// @namespace   dotfiles
// @description In dark mode, makes the light first render of a dark site dark.
// @match       *://*/*
// @run-at      document-start
// @noframes
// @grant       GM_getValue
// @grant       GM_setValue
// @version     1
// ==/UserScript==

// Some sites render a light theme first and load their dark theme later, so a
// reload flashes white. Only the colors of the page tell when it is dark, so
// this script records for each site whether the page was dark at the last
// visit. On the next load of a dark site, a dark cover paints the page until
// the page has a background, and a filter inverts the page while it shows
// light colors. Both stop when the page is dark. If a dark site
// changes to light, the first visit after the change stays inverted, and the
// script records the change for the next visit. Pages that Dark Reader
// changes are not recorded, because their dark colors are not their own.

const start = root => {
  const site = location.host
  // The background color of Dark Reader.
  const coverColor = 'rgb(24, 26, 27)'
  const points = [[0.5, 0.5], [0.1, 0.1], [0.9, 0.1], [0.1, 0.9], [0.9, 0.9]]

  // Computed colors can use any color space, so a canvas converts them to
  // sRGB bytes.
  const context = document.createElement('canvas').getContext('2d', { willReadFrequently: true })
  const colors = new Map()
  const toRgba = color => {
    if (!colors.has(color)) {
      context.clearRect(0, 0, 1, 1)
      context.fillStyle = color
      context.fillRect(0, 0, 1, 1)
      colors.set(color, context.getImageData(0, 0, 1, 1).data)
    }
    return colors.get(color)
  }
  const isOpaque = color => toRgba(color)[3] >= 128
  const isLight = color => {
    const [r, g, b] = toRgba(color)
    return (0.2126 * r + 0.7152 * g + 0.0722 * b) / 255 > 0.5
  }

  const hasDarkReader = () => root.hasAttribute('data-darkreader-mode') || document.querySelector('style.darkreader') !== null

  // Reads the colors of the page at a few points, without the cover. For a
  // running transition, it reads the end color. "own" is false while the page
  // has no background of its own, for example before its styles load.
  // "content" is true when an element other than html and body paints a
  // background at a point.
  const readPage = () => {
    const ends = new Map()
    for (const animation of document.getAnimations()) {
      if (animation.transitionProperty === 'background-color') {
        ends.set(animation.effect.target, animation.effect.getKeyframes().at(-1).backgroundColor)
      }
    }
    const background = element => ends.get(element) ?? getComputedStyle(element).backgroundColor
    const body = document.body
    const rootColor = background(root)
    const bodyColor = background(body)
    // The canvas gets the background of html, else the background of body,
    // else the default of the color scheme.
    let canvas = null
    if (isOpaque(rootColor) && rootColor !== coverColor) {
      canvas = rootColor
    } else if (isOpaque(bodyColor)) {
      canvas = bodyColor
    }
    let own = canvas !== null
    canvas ??= getComputedStyle(root).colorScheme.includes('dark') ? 'black' : 'white'

    let light = 0
    let content = false
    for (const [x, y] of points) {
      let color = canvas
      for (const element of document.elementsFromPoint(innerWidth * x, innerHeight * y)) {
        if (element === root) {
          break
        }
        if (element === body) {
          color = isOpaque(bodyColor) ? bodyColor : canvas
          break
        }
        const elementColor = background(element)
        if (isOpaque(elementColor)) {
          color = elementColor
          content = true
          break
        }
      }
      light += isLight(color) ? 1 : 0
    }
    own ||= content
    return { light: own && light * 2 > points.length, own, content }
  }

  const record = isDark => {
    if (GM_getValue(site) !== isDark) {
      GM_setValue(site, isDark)
    }
  }

  // Only a site that was dark at the last visit gets the cover and the
  // inversion. The cover paints the page dark until it has a background of
  // its own.
  const wasDark = GM_getValue(site) === true
  const style = document.createElement('style')
  const coverRule = `:where(:root) { background-color: ${coverColor}; }`
  // The filter on html also inverts the background of the page. The inverted
  // page has no transitions, so it changes from light to dark in the same
  // frame as the filter goes.
  const invertRule = `:root { filter: invert(1) hue-rotate(180deg) !important; }
    *, *::before, *::after { transition: none !important; }`
  if (wasDark) {
    style.textContent = coverRule
    root.append(style)
  }

  let done = false
  let scheduled = false
  const check = () => {
    scheduled = false
    if (done || !document.body) {
      return
    }
    if (hasDarkReader()) {
      stop()
      return
    }
    const page = readPage()
    if (!page.light && page.own) {
      record(true)
    }
    if (!wasDark) {
      return
    }
    const rules = page.light ? invertRule : coverRule
    if (style.textContent !== rules) {
      style.textContent = rules
    }
    if (!page.light && page.content) {
      stop()
    }
  }
  const schedule = () => {
    if (!scheduled && !done) {
      scheduled = true
      requestAnimationFrame(check)
    }
  }
  // On a dark site, the check runs before the next paint, so that no frame
  // shows the page with the wrong filter.
  const observer = new MutationObserver(() => (wasDark ? check() : schedule()))
  const events = ['load', 'transitionend', 'animationend', 'scroll', 'resize']
  const stop = () => {
    done = true
    style.remove()
    observer.disconnect()
    for (const type of events) {
      removeEventListener(type, schedule, true)
    }
  }
  // Firefox changes the text of a style element in place, so a new theme in a
  // style element is a characterData change.
  observer.observe(root, { childList: true, subtree: true, attributes: true, characterData: true })
  for (const type of events) {
    addEventListener(type, schedule, { capture: true, passive: true })
  }

  // A page that is light when the user leaves it is light now.
  const leave = () => {
    if (document.body && !hasDarkReader()) {
      const page = readPage()
      if (page.own) {
        record(!page.light)
      }
    }
  }
  document.addEventListener('visibilitychange', () => {
    if (document.visibilityState === 'hidden') {
      leave()
    }
  })
  addEventListener('pagehide', leave)
}

// Violentmonkey runs the script when the html element exists, but other
// injectors can run it before.
if (matchMedia('(prefers-color-scheme: dark)').matches) {
  if (document.documentElement) {
    start(document.documentElement)
  } else {
    new MutationObserver((_, observer) => {
      if (document.documentElement) {
        observer.disconnect()
        start(document.documentElement)
      }
    }).observe(document, { childList: true })
  }
}
