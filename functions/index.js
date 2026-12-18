// Love Plus Cloud Functions: deliver push notifications to the partner's phone.
//
// Pushes also wake the partner's app in the background, which is what keeps
// their home screen widgets (Status & Distance, ScribblePlus) up to date when
// the app is closed. Without these functions deployed, widgets only refresh
// when the partner opens the app.
//
// Uses the FCM HTTP v1 API (admin.messaging().send). The legacy
// sendToDevice API was shut down by Google and no longer delivers anything.

const functions = require('firebase-functions/v1');
const admin = require('firebase-admin');

admin.initializeApp();

const CHANNEL_ID = 'loveplus_high_importance_channel';

/** FCM data values must all be strings. */
function stringifyData(data) {
  const out = {};
  for (const [k, v] of Object.entries(data || {})) {
    if (v === undefined || v === null) continue;
    out[k] = typeof v === 'string' ? v : String(v);
  }
  return out;
}

/**
 * Sends one message to one device.
 * - Android: high priority, so the background handler runs right away even in Doze.
 * - iOS: content-available, so the app wakes to refresh its widgets.
 */
async function sendPush(token, { title, body, data }) {
  if (!token) return;
  const hasAlert = Boolean((title && title.length) || (body && body.length));
  const message = {
    token,
    data: stringifyData({ click_action: 'FLUTTER_NOTIFICATION_CLICK', ...data }),
    android: {
      priority: 'high',
      ...(hasAlert
        ? { notification: { channelId: CHANNEL_ID, sound: 'default' } }
        : {}),
    },
    apns: {
      headers: hasAlert
        ? { 'apns-priority': '10', 'apns-push-type': 'alert' }
        : { 'apns-priority': '5', 'apns-push-type': 'background' },
      payload: {
        aps: hasAlert
          ? { 'content-available': 1, sound: 'default' }
          : { 'content-available': 1 },
      },
    },
  };
  if (hasAlert) {
    message.notification = { title: title || '', body: body || '' };
  }

  try {
    await admin.messaging().send(message);
  } catch (e) {
    const code = e && e.code;
    if (
      code === 'messaging/registration-token-not-registered' ||
      code === 'messaging/invalid-registration-token'
    ) {
      console.warn('Skipping stale FCM token');
      return;
    }
    console.error('Error sending push:', e);
  }
}

async function getUser(uid) {
  if (!uid) return null;
  const doc = await admin.firestore().collection('users').doc(uid).get();
  return doc.exists ? doc.data() : null;
}

// Chat, OOTD and love-letter pushes come through notifications_queue (the app
// writes one doc per push), so there are no separate message/OOTD triggers:
// they would notify the partner twice.

// The app writes one document here per push (status, scribble, chat, theme...).
// Status and scribble pushes are what refresh the partner's widgets.
exports.onNotificationQueue = functions
  .region('europe-west2') // same region as the Firestore database
  .firestore
  .document('notifications_queue/{id}')
  .onCreate(async (snap) => {
    const data = snap.data();
    if (!data) return null;

    let token = data.toToken;
    // The sender may not have the partner's latest token; look it up fresh.
    if (data.recipientUid) {
      const recipient = await getUser(data.recipientUid);
      if (recipient && recipient.fcmToken) token = recipient.fcmToken;
    }
    if (!token) return null;

    const extra = data.data && typeof data.data === 'object' ? data.data : {};
    await sendPush(token, {
      title: (data.notification && data.notification.title) || data.title || '',
      body: (data.notification && data.notification.body) || data.body || '',
      data: {
        ...extra,
        type: extra.type || data.type || 'chat',
        chatId: extra.chatId || data.coupleId || '',
        senderId: extra.senderId || data.senderId || '',
      },
    });

    await snap.ref.update({ sentAt: admin.firestore.FieldValue.serverTimestamp() }).catch(() => null);
    return null;
  });
