/* Mobile-safe public resort photo preparation and URL fallback.
 * Keep the stored URL unchanged; only the displayed source can fall back.
 */
const PUBLIC_SITE = 'https://vacationdestinationfl.com';
const PUBLIC_RAW = 'https://raw.githubusercontent.com/Merci-Chi/vacationdestinations/main';
const IMAGE_PATH = /^\/images\/(?:[\w.%~-]+\/)*[\w.%~-]+\.(?:webp|jpe?g|png|avif|gif)$/i;
const SOURCE_LIMIT = 30 * 1024 * 1024;
export const UPLOAD_LIMIT = 5 * 1024 * 1024;

export function photoCandidates(value, allowLocal = false) {
  const source = String(value || '').trim();
  if (allowLocal && /^data:image\/(?:png|jpeg|webp);base64,[a-z0-9+/=]+$/i.test(source)) return [source];
  let url;
  try { url = new URL(source.startsWith('images/') ? '/' + source : source, PUBLIC_SITE); } catch { return []; }
  if ((!/^https:\/\//i.test(source) && !/^images\//i.test(source)) || url.protocol !== 'https:' || url.username || url.password) return [];
  const host = url.hostname.toLowerCase();
  let path = null;
  if (host === 'vacationdestinationfl.com' || host === 'www.vacationdestinationfl.com') path = url.pathname;
  if (host === 'merci-chi.github.io' && url.pathname.startsWith('/vacationdestinations/images/')) path = url.pathname.slice('/vacationdestinations'.length);
  if (host === 'raw.githubusercontent.com' && /^\/merci-chi\/vacationdestinations\/main\/images\//i.test(url.pathname)) path = url.pathname.replace(/^\/merci-chi\/vacationdestinations\/main/i, '');
  if (path && IMAGE_PATH.test(path) && !/(?:^|\/)(?:\.|%2e){1,2}(?:\/|$)|%2f|%5c/i.test(path)) {
    // Existing catalog files live in this public repository. Prefer its independent HTTPS
    // asset origin instead of relying on the public site's custom domain on mobile.
    return [...new Set([PUBLIC_RAW + path, url.href, PUBLIC_SITE + path])];
  }
  return [url.href];
}

const MIME_BY_EXT = {
  jpg:'image/jpeg',jpeg:'image/jpeg',png:'image/png',webp:'image/webp',
  heic:'image/heic',heif:'image/heif',avif:'image/avif'
};
const SUPPORTED_MIME = new Set(Object.values(MIME_BY_EXT).concat(['image/jpg','image/heic-sequence','image/heif-sequence']));
export function photoFileType(file) {
  if (!file || !file.size) throw new Error('Choose a nonempty image file.');
  if (file.size > SOURCE_LIMIT) throw new Error('Choose an image under 30 MB.');
  const extension = String(file.name || '').split('.').pop().toLowerCase();
  const mime = String(file.type || '').toLowerCase();
  if (SUPPORTED_MIME.has(mime)) return mime;
  if ((!mime || mime === 'application/octet-stream') && MIME_BY_EXT[extension]) return MIME_BY_EXT[extension];
  throw new Error('Choose a JPG, PNG, WebP, HEIC, HEIF or AVIF photo.');
}

async function decodePhoto(file, mime) {
  const input = file.type === mime ? file : file.slice(0, file.size, mime);
  if (typeof createImageBitmap === 'function') {
    try {
      const bitmap = await createImageBitmap(input, {imageOrientation:'from-image'});
      return {image:bitmap,width:bitmap.width,height:bitmap.height,close:()=>bitmap.close()};
    } catch { /* Safari's native image decoder handles formats that ImageBitmap cannot. */ }
  }
  const url = URL.createObjectURL(input);
  try {
    const image = await new Promise((resolve,reject) => {
      const img = new Image();
      img.onload = () => resolve(img);
      img.onerror = () => reject(new Error(/heic|heif/i.test(mime)
        ? 'This browser cannot open the HEIC photo. Choose a JPEG copy, or open it in an updated Safari browser.'
        : 'Unable to open this image. Choose another photo.'));
      img.src = url;
    });
    return {image,width:image.naturalWidth,height:image.naturalHeight,close:()=>URL.revokeObjectURL(url)};
  } catch (err) {
    URL.revokeObjectURL(url);
    throw err;
  }
}

function encodeJpeg(canvas, quality) {
  return new Promise((resolve,reject) => canvas.toBlob(
    blob => blob ? resolve(blob) : reject(new Error('Unable to prepare this photo. Choose a smaller image.')),
    'image/jpeg', quality
  ));
}
export async function preparePackagePhoto(file) {
  const type = photoFileType(file);
  const decoded = await decodePhoto(file, type);
  const canvas = document.createElement('canvas');
  try {
    if (!decoded.width || !decoded.height) throw new Error('This image has no usable dimensions.');
    const render = maxSide => {
      const scale = Math.min(1, maxSide / Math.max(decoded.width, decoded.height));
      canvas.width = Math.max(1, Math.round(decoded.width * scale));
      canvas.height = Math.max(1, Math.round(decoded.height * scale));
      const context = canvas.getContext('2d', {alpha:false});
      if (!context) throw new Error('Your browser could not prepare this photo.');
      context.fillStyle = '#ffffff';
      context.fillRect(0, 0, canvas.width, canvas.height);
      context.drawImage(decoded.image, 0, 0, canvas.width, canvas.height);
    };
    // Normalize into a broadly supported JPEG and drop source EXIF/geolocation metadata.
    render(2048);
    for (const quality of [.87,.75,.62]) {
      const blob = await encodeJpeg(canvas, quality);
      if (blob.size <= UPLOAD_LIMIT) return blob;
    }
    render(1440);
    const blob = await encodeJpeg(canvas, .72);
    if (blob.size > UPLOAD_LIMIT) throw new Error('Unable to reduce the photo below 5 MB. Choose a smaller image.');
    return blob;
  } finally {
    decoded.close();
    canvas.width = canvas.height = 0;
  }
}
export function blobAsDataURL(blob) {
  return new Promise((resolve,reject) => {
    const reader = new FileReader();
    reader.onload = () => resolve(reader.result);
    reader.onerror = () => reject(new Error('Unable to read photo.'));
    reader.readAsDataURL(blob);
  });
}
