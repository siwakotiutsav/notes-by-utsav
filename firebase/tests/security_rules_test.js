/**
 * Firebase Security Rules test suite for Notes by Utsav.
 * Run with Firebase Emulator Suite:
 *   npm i -D @firebase/rules-unit-testing mocha
 *   firebase emulators:exec "npx mocha firebase/tests/security_rules_test.js"
 */
const fs = require('fs');
const {
  initializeTestEnvironment,
  assertFails,
  assertSucceeds,
} = require('@firebase/rules-unit-testing');

describe('Notes by Utsav Firestore & Storage Security Rules', () => {
  let testEnv;

  before(async () => {
    testEnv = await initializeTestEnvironment({
      projectId: 'notes-by-utsav-rules-test',
      firestore: {
        rules: fs.readFileSync('firestore.rules', 'utf8'),
      },
      storage: {
        rules: fs.readFileSync('storage.rules', 'utf8'),
      },
    });
  });

  after(async () => {
    await testEnv.cleanup();
  });

  it('denies unauthenticated read/write to any notebook', async () => {
    const anon = testEnv.unauthenticatedContext().firestore();
    await assertFails(anon.doc('users/utsav/notebooks/nb1').get());
    await assertFails(
      anon.doc('users/utsav/notebooks/nb1').set({ title: 'Hack', version: 1 })
    );
  });

  it('allows owner to read and write their own notebooks', async () => {
    const utsavDb = testEnv.authenticatedContext('utsav').firestore();
    await assertSucceeds(
      utsavDb.doc('users/utsav/notebooks/nb1').set({
        title: 'Physics Notes',
        owner_uid: 'utsav',
        version: 1,
      })
    );
    await assertSucceeds(utsavDb.doc('users/utsav/notebooks/nb1').get());
  });

  it('prevents User B from accessing or modifying User A notebooks', async () => {
    const otherDb = testEnv.authenticatedContext('other_user').firestore();
    await assertFails(otherDb.doc('users/utsav/notebooks/nb1').get());
    await assertFails(
      otherDb.doc('users/utsav/notebooks/nb1').set({
        title: 'Overwrite',
        owner_uid: 'other_user',
        version: 2,
      })
    );
  });
});
