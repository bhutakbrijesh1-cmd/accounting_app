const {onDocumentCreated} = require("firebase-functions/v2/firestore");
const admin = require("firebase-admin");
const {setGlobalOptions} = require("firebase-functions/v2");

admin.initializeApp();

// Set default global region
setGlobalOptions({region: "asia-south1"});

exports.sendNotificationOnMessage = onDocumentCreated(
    "parties/{partyId}/messages/{messageId}",
    async (event) => {
      const snap = event.data;
      if (!snap) return;

      const data = snap.data();
      const partyId = event.params.partyId;
      const senderType = data.sender_type;
      
      let title = "New Message";
      let body = data.message || "Sent an attachment";
      
      if (senderType === 'admin') {
         title = 'New Message from Admin';
      } else {
         const partySnap = await admin.firestore().collection('parties').doc(partyId).get();
         if (partySnap.exists) {
            title = partySnap.data().name || 'Your Party';
         }
      }

      // Payload configuration for Firebase Cloud Messaging
      const payload = {
        notification: {
          title: title,
          body: body,
        },
        data: {
            "click_action": "FLUTTER_NOTIFICATION_CLICK",
            "type": "message",
            "partyId": partyId
        },
        topic: senderType === 'admin' ? `party_${partyId}` : 'admin_users'
      };

      try {
        await admin.messaging().send(payload);
        console.log(`Notification sent for topic ${payload.topic}`);
      } catch (error) {
        console.error("Error sending notification:", error);
      }
    }
);

exports.sendCallSignal = onDocumentCreated(
    "signals/{userId}/messages/{signalId}",
    async (event) => {
        const snap = event.data;
        if (!snap) return;
  
        const data = snap.data();
        const toUserId = event.params.userId;
        const fromUserId = data.from;
        const type = data.type; // offer, answer, ice-candidate, end-call

        if (type !== 'offer') return; // Only notify on new calls
        
        let callerName = "Incoming Call";
        if (fromUserId === 'admin') {
           callerName = "Admin";
        } else {
           const partySnap = await admin.firestore().collection('parties').doc(fromUserId).get();
           if (partySnap.exists) {
              callerName = partySnap.data().name || fromUserId;
           }
        }

        const payload = {
            data: {
                "click_action": "FLUTTER_NOTIFICATION_CLICK",
                "type": "call",
                "callerName": callerName,
                "callerId": fromUserId
            },
            topic: `user_${toUserId}` // We will need to subscribe users to their specific topic
        };

        try {
            await admin.messaging().send(payload);
            console.log(`Call signal sent to ${toUserId} from ${fromUserId}`);
        } catch (error) {
            console.error("Error sending call signal:", error);
        }
    }
);
