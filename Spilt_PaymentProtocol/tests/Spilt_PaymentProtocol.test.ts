import { describe, expect, it, beforeEach } from 'vitest';
import { Cl } from '@stacks/transactions';

const accounts = simnet.getAccounts();
const deployer = accounts.get('deployer')!;
const alice = accounts.get('wallet_1')!;
const bob = accounts.get('wallet_2')!;
const charlie = accounts.get('wallet_3')!;

describe('Split Payment Protocol', () => {
  beforeEach(() => {
    simnet.setEpoch('3.0');
  });

  describe('create-split', () => {
    it('creates a split with valid recipients and percentages', () => {
      const response = simnet.callPublicFn(
        'split-payment',
        'create-split',
        [
          Cl.stringAscii('Team Payment'),
          Cl.stringAscii('Monthly team revenue split'),
          Cl.list([Cl.principal(alice), Cl.principal(bob)]),
          Cl.list([Cl.uint(60), Cl.uint(40)]),
          Cl.bool(false)
        ],
        deployer
      );

      expect(response.result).toBeOk(Cl.uint(1));
    });

    it('fails when percentages do not sum to 100', () => {
      const response = simnet.callPublicFn(
        'split-payment',
        'create-split',
        [
          Cl.stringAscii('Invalid Split'),
          Cl.stringAscii('Test'),
          Cl.list([Cl.principal(alice), Cl.principal(bob)]),
          Cl.list([Cl.uint(50), Cl.uint(30)]),
          Cl.bool(false)
        ],
        deployer
      );

      expect(response.result).toBeErr(Cl.uint(206)); // err-invalid-percentage
    });

    it('fails with empty name', () => {
      const response = simnet.callPublicFn(
        'split-payment',
        'create-split',
        [
          Cl.stringAscii(''),
          Cl.stringAscii('Test'),
          Cl.list([Cl.principal(alice)]),
          Cl.list([Cl.uint(100)]),
          Cl.bool(false)
        ],
        deployer
      );

      expect(response.result).toBeErr(Cl.uint(203)); // err-invalid-input
    });

    it('fails when recipients and percentages length mismatch', () => {
      const response = simnet.callPublicFn(
        'split-payment',
        'create-split',
        [
          Cl.stringAscii('Mismatch Split'),
          Cl.stringAscii('Test'),
          Cl.list([Cl.principal(alice), Cl.principal(bob)]),
          Cl.list([Cl.uint(100)]),
          Cl.bool(false)
        ],
        deployer
      );

      expect(response.result).toBeErr(Cl.uint(203)); // err-invalid-input
    });
  });

  describe('send-payment', () => {
    it('distributes payment correctly among recipients', () => {
      // Create split
      simnet.callPublicFn(
        'split-payment',
        'create-split',
        [
          Cl.stringAscii('Test Split'),
          Cl.stringAscii('Test'),
          Cl.list([Cl.principal(alice), Cl.principal(bob)]),
          Cl.list([Cl.uint(70), Cl.uint(30)]),
          Cl.bool(false)
        ],
        deployer
      );

      // Send payment
      const payment = simnet.callPublicFn(
        'split-payment',
        'send-payment',
        [Cl.uint(1), Cl.uint(1000)],
        charlie
      );

      expect(payment.result).toBeOk(Cl.uint(1));

      // Check alice's claimable (70%)
      const aliceBalance = simnet.callReadOnlyFn(
        'split-payment',
        'calculate-claimable',
        [Cl.uint(1), Cl.principal(alice)],
        deployer
      );
      expect(aliceBalance.result).toBeOk(Cl.uint(700));

      // Check bob's claimable (30%)
      const bobBalance = simnet.callReadOnlyFn(
        'split-payment',
        'calculate-claimable',
        [Cl.uint(1), Cl.principal(bob)],
        deployer
      );
      expect(bobBalance.result).toBeOk(Cl.uint(300));
    });

    it('fails for non-existent split', () => {
      const response = simnet.callPublicFn(
        'split-payment',
        'send-payment',
        [Cl.uint(999), Cl.uint(1000)],
        charlie
      );

      expect(response.result).toBeErr(Cl.uint(201)); // err-not-found
    });

    it('fails for paused split', () => {
      // Create and pause split
      simnet.callPublicFn(
        'split-payment',
        'create-split',
        [
          Cl.stringAscii('Paused Split'),
          Cl.stringAscii('Test'),
          Cl.list([Cl.principal(alice)]),
          Cl.list([Cl.uint(100)]),
          Cl.bool(false)
        ],
        deployer
      );

      simnet.callPublicFn('split-payment', 'pause-split', [Cl.uint(1)], deployer);

      // Try to send payment
      const response = simnet.callPublicFn(
        'split-payment',
        'send-payment',
        [Cl.uint(1), Cl.uint(1000)],
        charlie
      );

      expect(response.result).toBeErr(Cl.uint(210)); // err-split-inactive
    });
  });

  describe('claim-balance', () => {
    it('allows recipient to claim their balance', () => {
      // Setup split and payment
      simnet.callPublicFn(
        'split-payment',
        'create-split',
        [
          Cl.stringAscii('Claim Test'),
          Cl.stringAscii('Test'),
          Cl.list([Cl.principal(alice)]),
          Cl.list([Cl.uint(100)]),
          Cl.bool(false)
        ],
        deployer
      );

      simnet.callPublicFn(
        'split-payment',
        'send-payment',
        [Cl.uint(1), Cl.uint(1000)],
        charlie
      );

      // Claim
      const claim = simnet.callPublicFn(
        'split-payment',
        'claim-balance',
        [Cl.uint(1)],
        alice
      );

      expect(claim.result).toBeOk(Cl.uint(1000));

      // Verify balance is now zero
      const balance = simnet.callReadOnlyFn(
        'split-payment',
        'calculate-claimable',
        [Cl.uint(1), Cl.principal(alice)],
        deployer
      );
      expect(balance.result).toBeOk(Cl.uint(0));
    });

    it('fails when nothing to claim', () => {
      simnet.callPublicFn(
        'split-payment',
        'create-split',
        [
          Cl.stringAscii('Empty Claim'),
          Cl.stringAscii('Test'),
          Cl.list([Cl.principal(alice)]),
          Cl.list([Cl.uint(100)]),
          Cl.bool(false)
        ],
        deployer
      );

      const response = simnet.callPublicFn(
        'split-payment',
        'claim-balance',
        [Cl.uint(1)],
        alice
      );

      expect(response.result).toBeErr(Cl.uint(209)); // err-nothing-to-claim
    });

    it('fails for non-recipient', () => {
      simnet.callPublicFn(
        'split-payment',
        'create-split',
        [
          Cl.stringAscii('Non-recipient Test'),
          Cl.stringAscii('Test'),
          Cl.list([Cl.principal(alice)]),
          Cl.list([Cl.uint(100)]),
          Cl.bool(false)
        ],
        deployer
      );

      const response = simnet.callPublicFn(
        'split-payment',
        'claim-balance',
        [Cl.uint(1)],
        bob
      );

      expect(response.result).toBeErr(Cl.uint(201)); // err-not-found
    });
  });

  describe('update-recipient-percentage', () => {
    it('allows creator to update percentage on mutable split', () => {
      simnet.callPublicFn(
        'split-payment',
        'create-split',
        [
          Cl.stringAscii('Mutable Split'),
          Cl.stringAscii('Test'),
          Cl.list([Cl.principal(alice), Cl.principal(bob)]),
          Cl.list([Cl.uint(50), Cl.uint(50)]),
          Cl.bool(false)
        ],
        deployer
      );

      const response = simnet.callPublicFn(
        'split-payment',
        'update-recipient-percentage',
        [Cl.uint(1), Cl.principal(alice), Cl.uint(70)],
        deployer
      );

      expect(response.result).toBeOk(Cl.bool(true));
    });

    it('fails on immutable split', () => {
      simnet.callPublicFn(
        'split-payment',
        'create-split',
        [
          Cl.stringAscii('Immutable Split'),
          Cl.stringAscii('Test'),
          Cl.list([Cl.principal(alice)]),
          Cl.list([Cl.uint(100)]),
          Cl.bool(true)
        ],
        deployer
      );

      const response = simnet.callPublicFn(
        'split-payment',
        'update-recipient-percentage',
        [Cl.uint(1), Cl.principal(alice), Cl.uint(50)],
        deployer
      );

      expect(response.result).toBeErr(Cl.uint(202)); // err-unauthorized
    });

    it('fails when non-creator tries to update', () => {
      simnet.callPublicFn(
        'split-payment',
        'create-split',
        [
          Cl.stringAscii('Auth Test'),
          Cl.stringAscii('Test'),
          Cl.list([Cl.principal(alice)]),
          Cl.list([Cl.uint(100)]),
          Cl.bool(false)
        ],
        deployer
      );

      const response = simnet.callPublicFn(
        'split-payment',
        'update-recipient-percentage',
        [Cl.uint(1), Cl.principal(alice), Cl.uint(50)],
        alice
      );

      expect(response.result).toBeErr(Cl.uint(202)); // err-unauthorized
    });
  });

  describe('add-recipient', () => {
    it('allows adding recipient to mutable split', () => {
      simnet.callPublicFn(
        'split-payment',
        'create-split',
        [
          Cl.stringAscii('Add Recipient Test'),
          Cl.stringAscii('Test'),
          Cl.list([Cl.principal(alice)]),
          Cl.list([Cl.uint(100)]),
          Cl.bool(false)
        ],
        deployer
      );

      const response = simnet.callPublicFn(
        'split-payment',
        'add-recipient',
        [Cl.uint(1), Cl.principal(bob), Cl.uint(50)],
        deployer
      );

      expect(response.result).toBeOk(Cl.bool(true));

      // Verify recipient was added
      const isMember = simnet.callReadOnlyFn(
        'split-payment',
        'is-split-member',
        [Cl.principal(bob), Cl.uint(1)],
        deployer
      );
      expect(isMember.result).toBeBool(true);
    });

    it('fails to add duplicate recipient', () => {
      simnet.callPublicFn(
        'split-payment',
        'create-split',
        [
          Cl.stringAscii('Duplicate Test'),
          Cl.stringAscii('Test'),
          Cl.list([Cl.principal(alice)]),
          Cl.list([Cl.uint(100)]),
          Cl.bool(false)
        ],
        deployer
      );

      const response = simnet.callPublicFn(
        'split-payment',
        'add-recipient',
        [Cl.uint(1), Cl.principal(alice), Cl.uint(50)],
        deployer
      );

      expect(response.result).toBeErr(Cl.uint(204)); // err-already-exists
    });
  });

  describe('remove-recipient', () => {
    it('allows removing recipient from mutable split', () => {
      simnet.callPublicFn(
        'split-payment',
        'create-split',
        [
          Cl.stringAscii('Remove Test'),
          Cl.stringAscii('Test'),
          Cl.list([Cl.principal(alice), Cl.principal(bob)]),
          Cl.list([Cl.uint(60), Cl.uint(40)]),
          Cl.bool(false)
        ],
        deployer
      );

      const response = simnet.callPublicFn(
        'split-payment',
        'remove-recipient',
        [Cl.uint(1), Cl.principal(bob)],
        deployer
      );

      expect(response.result).toBeOk(Cl.bool(true));
    });
  });

  describe('pause and resume', () => {
    it('allows creator to pause and resume split', () => {
      simnet.callPublicFn(
        'split-payment',
        'create-split',
        [
          Cl.stringAscii('Pause Test'),
          Cl.stringAscii('Test'),
          Cl.list([Cl.principal(alice)]),
          Cl.list([Cl.uint(100)]),
          Cl.bool(false)
        ],
        deployer
      );

      // Pause
      const pauseResponse = simnet.callPublicFn(
        'split-payment',
        'pause-split',
        [Cl.uint(1)],
        deployer
      );
      expect(pauseResponse.result).toBeOk(Cl.bool(true));

      // Resume
      const resumeResponse = simnet.callPublicFn(
        'split-payment',
        'resume-split',
        [Cl.uint(1)],
        deployer
      );
      expect(resumeResponse.result).toBeOk(Cl.bool(true));
    });
  });

  describe('close-split', () => {
    it('allows creator to close split', () => {
      simnet.callPublicFn(
        'split-payment',
        'create-split',
        [
          Cl.stringAscii('Close Test'),
          Cl.stringAscii('Test'),
          Cl.list([Cl.principal(alice)]),
          Cl.list([Cl.uint(100)]),
          Cl.bool(false)
        ],
        deployer
      );

      const response = simnet.callPublicFn(
        'split-payment',
        'close-split',
        [Cl.uint(1)],
        deployer
      );

      expect(response.result).toBeOk(Cl.bool(true));
    });
  });
});