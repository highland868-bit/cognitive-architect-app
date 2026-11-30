// Saves a text file for the Export button (see lib/services/file_saver.dart).
// The file is made inside the browser; this code sends nothing over the network.
window.cognitiveSaveTextFile = async function (fileName, text) {
  try {
    const nav = window.navigator;
    // iPads can identify themselves as Macs, but Macs have no touch screen.
    const isIOS = /iPhone|iPad|iPod/.test(nav.userAgent) ||
      (/Macintosh/.test(nav.userAgent) && nav.maxTouchPoints > 1);
    // The leading byte-order mark helps text viewers show quotes and emoji.
    const parts = ['﻿', text];

    if (isIOS) {
      // A plain download can strand a Home Screen app on the file, so use
      // the share sheet ("Save to Files") or nothing.
      if (!nav.share || !nav.canShare) return 'unsupported';
      const file = new File(parts, fileName, { type: 'text/plain' });
      if (!nav.canShare({ files: [file] })) return 'unsupported';
      await nav.share({ files: [file] });
      return 'shared';
    }

    const url = URL.createObjectURL(new Blob(parts, { type: 'text/plain;charset=utf-8' }));
    const link = document.createElement('a');
    link.href = url;
    link.download = fileName;
    document.body.appendChild(link);
    link.click();
    link.remove();
    setTimeout(() => URL.revokeObjectURL(url), 60000);
    return 'downloaded';
  } catch (e) {
    if (e && e.name === 'AbortError') return 'cancelled';
    return 'error: ' + ((e && e.message) || e);
  }
};
