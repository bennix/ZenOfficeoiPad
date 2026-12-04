import { zlibSync, unzlibSync, deflateSync as rawDeflate, inflateSync as rawInflate } from 'fflate'
export const deflateSync = zlibSync
export const inflateSync = unzlibSync
export const deflateRawSync = rawDeflate
export const inflateRawSync = rawInflate
