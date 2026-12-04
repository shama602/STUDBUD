const { initializeApp } = require('firebase-admin/app');
const { defineSecret } = require('firebase-functions/params');
const { HttpsError, onCall } = require('firebase-functions/v2/https');

initializeApp();

const geminiApiKey = defineSecret('GEMINI_API_KEY');
const endpoint = 'https://generativelanguage.googleapis.com/v1beta/interactions';
const model = 'gemini-3-flash-preview';
const apiRevision = '2026-05-20';

exports.generateStudyPlan = onCall(
  {
    region: 'us-central1',
    secrets: [geminiApiKey],
    timeoutSeconds: 60,
    maxInstances: 10,
  },
  async (request) => {
    if (!request.auth) {
      throw new HttpsError('unauthenticated', 'Sign in before requesting a study plan.');
    }

    const { sessionHistory, subjectFocus } = request.data || {};
    if (!Array.isArray(sessionHistory) || sessionHistory.length > 8) {
      throw new HttpsError('invalid-argument', 'Session history must be an array of at most 8 sessions.');
    }
    if (subjectFocus != null && (typeof subjectFocus !== 'string' || subjectFocus.length > 120)) {
      throw new HttpsError('invalid-argument', 'Subject focus must be 120 characters or fewer.');
    }
    if (JSON.stringify(sessionHistory).length > 50000) {
      throw new HttpsError('invalid-argument', 'Session history is too large.');
    }

    const subjectLine = subjectFocus ? `They are currently studying: ${subjectFocus}\n` : '';
    const prompt = `You are StudBud, an AI study mentor. Below is a JSON array of the learner's recent study sessions. Each session contains engagement snapshots with focusScore (0-100), attentionPercentage, engagementLevel, fatigueLevel, eyesClosed, and lookingAway readings taken periodically throughout the session.

Based on this behavioral history, generate:
1. A short (2-3 sentence) summary of their recent focus/fatigue pattern.
2. A personalized study schedule recommendation (session length + break pattern, e.g. a Pomodoro variant tuned to when their focus tends to drop).
3. One concrete revision or quiz suggestion.
4. A short, genuine motivational note (not generic).

${subjectLine}Session history JSON:
${JSON.stringify(sessionHistory)}

Keep the whole response under 150 words, plain text, no markdown headers.`;

    let response;
    try {
      response = await fetch(endpoint, {
        method: 'POST',
        headers: {
          'x-goog-api-key': geminiApiKey.value(),
          'Content-Type': 'application/json',
          'Api-Revision': apiRevision,
        },
        body: JSON.stringify({ model, input: prompt }),
        signal: AbortSignal.timeout(45000),
      });
    } catch (error) {
      console.error('Gemini request failed', error);
      throw new HttpsError('unavailable', 'The study plan service is temporarily unavailable.');
    }

    if (!response.ok) {
      console.error('Gemini API returned status', response.status, await response.text());
      throw new HttpsError('internal', 'Could not generate a study plan.');
    }

    const result = await response.json();
    const text = extractText(result);
    if (!text) {
      console.error('Gemini response contained no text output');
      throw new HttpsError('internal', 'The study plan service returned an unexpected response.');
    }
    return { text };
  },
);

function extractText(body) {
  if (!Array.isArray(body.steps)) return '';
  return body.steps
    .filter((step) => step && step.type === 'model_output' && Array.isArray(step.content))
    .flatMap((step) => step.content)
    .filter((block) => block && block.type === 'text' && typeof block.text === 'string')
    .map((block) => block.text)
    .join('')
    .trim();
}
