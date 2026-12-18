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

function partnerOf(coupleData, uid) {
  return coupleData.user1 === uid ? coupleData.user2 : coupleData.user1;
}

exports.onNewMessage = functions.firestore
  .document('couples/{coupleId}/messages/{messageId}')
  .onCreate(async (snap, context) => {
    const data = snap.data();
    if (!data) return null;

    const coupleId = context.params.coupleId;
    const senderId = data.senderId;

    const coupleDoc = await admin.firestore().collection('couples').doc(coupleId).get();
    if (!coupleDoc.exists) return null;
    const coupleData = coupleDoc.data();

    // System messages (love letters) carry the real author in realSenderId.
    const actualSenderId = senderId === 'system' ? data.realSenderId : senderId;
    if (!actualSenderId) return null;
    const receiverId = partnerOf(coupleData, actualSenderId);
    if (!receiverId) return null;

    const receiver = await getUser(receiverId);
    if (!receiver || !receiver.fcmToken) return null;
    const sender = await getUser(actualSenderId);
    const senderName = (sender && sender.name) || 'Your partner';

    let title;
    let body;
    if (senderId === 'system') {
      title = '\u{1F48C} New Love Letter';
      body = data.text || `${senderName} just posted a letter.`;
    } else if (data.type === 'image') {
      title = `\u{1F4F8} ${senderName} sent a photo`;
      body = 'Tap to view';
    } else if (data.type === 'video') {
      title = `\u{1F3A5} ${senderName} sent a video`;
      body = 'Tap to view';
    } else {
      title = `\u{1F4AC} New message from ${senderName}`;
      body = data.text && data.text.length > 50 ? data.text.substring(0, 50) + '...' : (data.text || '');
    }

    const msgType = senderId === 'system' || data.type === 'love_board_post' ? 'memo' : 'chat';

    await sendPush(receiver.fcmToken, {
      title,
      body,
      data: { type: msgType, chatId: coupleId, senderId: actualSenderId },
    });
    return null;
  });

exports.onNewOotd = functions.firestore
  .document('couples/{coupleId}/ootd/{uid}')
  .onWrite(async (change, context) => {
    if (!change.after.exists) return null;
    const beforeData = change.before.data();
    const afterData = change.after.data();

    // Only a new upload (new timestamp), not hype/reaction updates.
    if (
      beforeData && beforeData.timestamp && afterData.timestamp &&
      beforeData.timestamp.isEqual(afterData.timestamp)
    ) {
      return null;
    }

    const coupleId = context.params.coupleId;
    const senderId = context.params.uid;

    const coupleDoc = await admin.firestore().collection('couples').doc(coupleId).get();
    if (!coupleDoc.exists) return null;
    const receiverId = partnerOf(coupleDoc.data(), senderId);
    if (!receiverId) return null;

    const receiver = await getUser(receiverId);
    if (!receiver || !receiver.fcmToken) return null;
    const sender = await getUser(senderId);
    const senderName = (sender && sender.name) || 'Your partner';

    await sendPush(receiver.fcmToken, {
      title: '\u{1F455} New Outfit of the Day!',
      body: `${senderName} just posted their OOTD. Tap to check it out!`,
      data: { type: 'ootd', chatId: coupleId, senderId },
    });
    return null;
  });

// The app writes one document here per push (status, scribble, chat, theme...).
// Status and scribble pushes are what refresh the partner's widgets.
exports.onNotificationQueue = functions.firestore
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
