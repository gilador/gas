(() => {
  const optedOut = navigator.globalPrivacyControl || [navigator.doNotTrack, window.doNotTrack].some((value) => value === '1' || value === 'yes');
  const robot = navigator.webdriver || /bot|crawl|spider|headless|lighthouse/i.test(navigator.userAgent);
  if (location.hostname !== 'gas.gor84.com' || optedOut || robot) return;

  const random = crypto.getRandomValues(new Uint8Array(16));
  // PostHog accepts only a version 7 UUID, which starts with the time, as a session ID
  const time = Date.now().toString(16).padStart(12, '0');
  random[6] = (random[6] & 0x0f) | 0x70;
  random[8] = (random[8] & 0x3f) | 0x80;
  const hex = time + Array.from(random.slice(6), (byte) => byte.toString(16).padStart(2, '0')).join('');
  const visit = hex.replace(/^(.{8})(.{4})(.{4})(.{4})(.{12})$/, '$1-$2-$3-$4-$5');

  const query = new URLSearchParams(location.search);
  const campaign = {};
  ['utm_source', 'utm_medium', 'utm_campaign', 'utm_content', 'utm_term'].forEach((name) => {
    if (query.get(name)) campaign[name] = query.get(name);
  });
  const tags = new URLSearchParams(campaign).toString();
  const referrer = /^[a-z-]+:\/\/([^/?#]+)/.exec(document.referrer);

  function send(event, extra) {
    const properties = {
      app: 'gas',
      surface: 'site',
      $current_url: location.origin + location.pathname + (tags && `?${tags}`),
      $host: location.host,
      $pathname: location.pathname,
      $referrer: referrer ? `${referrer[0]}/` : '$direct',
      $referring_domain: referrer ? referrer[1] : '$direct',
      $session_id: visit,
      $process_person_profile: false,
      $geoip_disable: true,
      ...campaign,
      ...extra,
    };
    fetch('https://eu.i.posthog.com/i/v0/e/', {
      method: 'POST',
      keepalive: true,
      credentials: 'omit',
      body: JSON.stringify({
        api_key: 'phc_8GfjFuRsSxdJiQpMEgwzvW9qVO6aqtRiJi1KmM0JKPj',
        event,
        distinct_id: visit,
        properties,
      }),
    }).catch(() => {});
  }

  document.querySelectorAll('[data-download]').forEach((element) => {
    function clicked(event) {
      if (event.type === 'auxclick' && event.button !== 1) return;
      send('gas_site_download_clicked', {
        os: element.dataset.download,
        method: element.matches('.copy') ? 'homebrew' : 'release',
        placement: element.closest('.hero') ? 'hero' : 'install',
      });
    }
    element.addEventListener('click', clicked);
    if (element.matches('a')) element.addEventListener('auxclick', clicked);
  });

  send('$pageview');
})();
