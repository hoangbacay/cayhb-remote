// What this device is. Only one with a mouse gets what is made for a PC.

export const DESK = matchMedia('(hover: hover) and (pointer: fine)').matches
export const NAME = DESK ? 'PC' : 'iPhone'

// What guards the key of this device, as its maker calls it.
export const LOCK = navigator.userAgent.includes('Windows') ? 'Windows Hello' : DESK ? 'Touch ID' : 'Face ID'
