const assert = require('node:assert/strict');
const test = require('node:test');
const {
  SemaphoreApiError,
  getSemaphoreConfig,
  sendSemaphoreSms,
} = require('./semaphore_sms');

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

  assert.equal(result, 1001);
  assert.equal(requests.length, 2);
  assert.equal(requests[0].url, 'https://api.semaphore.co/api/v4/messages');
  assert.equal(requests[0].form.get('apikey'), 'secret-key');
  assert.equal(requests[0].form.get('sendername'), 'Dayung');
  assert.equal(requests[0].form.get('number').split(',').length, 1000);
  assert.equal(requests[1].form.get('number').split(',').length, 1);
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
