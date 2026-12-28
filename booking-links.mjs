const validId = id => typeof id === 'string' && /^[a-z0-9_-]{2,100}$/.test(id);

export function generalBookingLink(siteUrl) {
  return new URL('/book', siteUrl).href;
}

export function packageBookingLink(siteUrl, pkg) {
  if (!pkg?.published) throw Error('Publish this package before sharing it.');
  if (!validId(pkg.id)) throw Error('This package does not have a valid public booking ID.');
  // Use a trailing slash before the query so GitHub Pages does not have to
  // redirect the package-specific link (which could drop query parameters).
  const url = new URL('/book/',siteUrl);
  url.searchParams.set('package',pkg.id);
  return url.href;
}

export function facebookShareLink(url) {
  const share = new URL('https://www.facebook.com/sharer/sharer.php');
  share.searchParams.set('u',url);
  return share.href;
}
