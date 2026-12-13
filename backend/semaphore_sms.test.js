const assert = require('node:assert/strict');
const test = require('node:test');
const {
  SemaphoreApiError,
  getSemaphoreConfig,
  normalizePhilippineMobileNumber,
  sendSemaphoreSms,
} = require('./semaphore_sms');

test('Philippine mobile number normalization accepts local and international forms', () => {
  assert.equal(normalizePhilippineMobileNumber('09171234567'), '639171234567');
  assert.equal(normalizePhilippineMobileNumber('+63 917-123-4567'), '639171234567');
  assert.equal(normalizePhilippineMobileNumber('9171234567'), '639171234567');
  assert.equal(normalizePhilippineMobileNumber('12345'), null);
  assert.equal(normalizePhilippineMobileNumber(null), null);
});

test('Semaphore config requires an API key and trims optional sender name', () => {
  assert.equal(getSemaphoreConfig({}), null);
  assert.deepEqual(
    getSemaphoreConfig({
      SEMAPHORE_API_KEY: ' api-key ',
      SEMAPHORE_SENDER_NAME: ' Dayung ',
    }),
    { apiKey: 'api-key', senderName: 'Dayung' },
  );
});

test('Semaphore requests batch recipients and include the configured sender', async () => {
  const requests = [];
  const result = await sendSemaphoreSms({
    config: { apiKey: 'secret-key', senderName: 'Dayung' },
    numbers: Array.from({ length: 1001 }, (_, index) => `09${index}`),
    message: 'Announcement',
    fetchImpl: async (url, options) => {
      const form = new URLSearchParams(options.body);
      requests.push({ url, form });
      return {
        ok: true,
        status: 200,
        text: async () => JSON.stringify(
          form.get('number').split(',').map(() => ({ status: 'Queued' })),
        ),
      };
    },
  });

  assert.equal(result.acceptedCount, 1001);
  assert.equal(result.results.length, 1001);
  assert.equal(requests.length, 2);
  assert.equal(requests[0].url, 'https://api.semaphore.co/api/v4/messages');
  assert.equal(requests[0].form.get('apikey'), 'secret-key');
  assert.equal(requests[0].form.get('sendername'), 'Dayung');
  assert.equal(requests[0].form.get('number').split(',').length, 1000);
  assert.equal(requests[1].form.get('number').split(',').length, 1);
});

test('Semaphore results include per-recipient message and billing details', async () => {
  const result = await sendSemaphoreSms({
    config: { apiKey: 'secret-key', senderName: 'Dayung' },
    numbers: ['639171234567', '639181234567'],
    message: '[Dayung] Meeting\nTomorrow 🛶',
    fetchImpl: async () => ({
      ok: true,
      status: 200,
      text: async () => JSON.stringify([
        {
          sender_name: 'Dayung',
          recipient: '639171234567',
          message: '[Dayung] Meeting\nTomorrow 🛶',
          cost: '0.50',
          message_count: '2',
          source: 'Api',
          type: 'plain',
          status: 'Queued',
        },
        {
          recipient: '639181234567',
          status: 'Failed',
        },
      ]),
    }),
  });

  assert.equal(result.acceptedCount, 1);
  assert.deepEqual(result.results[0], {
    accepted: true,
    senderName: 'Dayung',
    recipient: '639171234567',
    message: '[Dayung] Meeting\nTomorrow 🛶',
    cost: 0.5,
    messageLength: Array.from('[Dayung] Meeting\nTomorrow 🛶').length,
    smsLength: 2,
    source: 'Api',
    type: 'plain',
    status: 'Queued',
  });
  assert.equal(result.results[1].status, 'Failed');
  assert.equal(result.results[1].smsLength, null);
});

test('Semaphore HTTP errors are surfaced as provider errors', async () => {
  await assert.rejects(
    sendSemaphoreSms({
      config: { apiKey: 'secret-key', senderName: '' },
      numbers: ['09123456789'],
      message: 'Announcement',
      fetchImpl: async () => ({
        ok: false,
        status: 401,
        text: async () => '{"error":"invalid API key"}',
      }),
    }),
    (error) => {
      assert.ok(error instanceof SemaphoreApiError);
      assert.match(error.message, /HTTP 401/);
      return true;
    },
  );
});
