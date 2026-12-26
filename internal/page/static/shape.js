// Draws the pointer as it looks on the Mac. It is an arrow until the Mac says more, and whenever its
// picture cannot be shown.
export class Shape {
  #arrow
  #canvas
  #turn = 0 // a picture takes a moment to unpack, and the last one counts

  constructor(box) {
    this.#arrow = box.querySelector('svg')
    this.#canvas = box.querySelector('canvas')
  }

  // The tip is at x and y in a picture that is w by h large.
  async show({ png, x = 0, y = 0, w, h }) {
    const turn = ++this.#turn
    const picture = png && await unpack(png).catch(() => null)
    if (turn !== this.#turn) return
    const canvas = this.#canvas
    if (picture) {
      canvas.width = picture.width
      canvas.height = picture.height
      canvas.getContext('2d').drawImage(picture, 0, 0)
      Object.assign(canvas.style, { width: `${w}px`, height: `${h}px`, left: `${-x}px`, top: `${-y}px` })
    }
    canvas.hidden = !picture
    this.#arrow.toggleAttribute('hidden', Boolean(picture))
  }
}

const unpack = png => createImageBitmap(new Blob([Uint8Array.from(atob(png), c => c.charCodeAt(0))], { type: 'image/png' }))
