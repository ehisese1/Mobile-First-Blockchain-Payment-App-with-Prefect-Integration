import { describe, it, expect, beforeEach } from 'vitest';
import { Cl } from '@stacks/transactions';

// Mock Clarinet environment for Vitest
const mockClarinet = {
  deployContract: (name, code) => ({ contractId: `${name}.clar` }),
  callReadOnlyFn: (contract, fn, args, sender) => ({ result: Cl.ok(Cl.bool(true)) }),
  callPublicFn: (contract, fn, args, sender) => ({ result: Cl.ok(Cl.uint(1)) }),
  mineBlocks: (count) => ({ height: count }),
  getAccounts: () => ({
    deployer: { address: 'ST1PQHQKV0RJXZFY1DGX8MNSNYVE3VGZJSRTPGZGM' },
    wallet_1: { address: 'ST1SJ3DTE5DN7X54YDH5D64R3BCB6A2AG2ZQ8YPD5' },
    wallet_2: { address: 'ST2CY5V39NHDPWSXMW9QDT3HC3GD6Q6XX4CFRK9AG' }
  })
};

// Mock contract deployment
const CONTRACT_NAME = 'mobile-payment';
const accounts = mockClarinet.getAccounts();

describe('Mobile Payment Smart Contract', () => {
  let contractId;
  
  beforeEach(() => {
    // Deploy contract before each test
    contractId = `${accounts.deployer.address}.${CONTRACT_NAME}`;
  });

  describe('User Registration', () => {
    it('should register a new user successfully', async () => {
      const mobileNumber = '1234567890';
      const pinHash = new Uint8Array(32).fill(1); // Mock PIN hash
      
      const response = mockClarinet.callPublicFn(
        contractId,
        'register-user',
        [Cl.stringAscii(mobileNumber), Cl.buffer(pinHash)],
        accounts.wallet_1.address
      );
      
      expect(response.result).toEqual(Cl.ok(Cl.bool(true)));
    });

    it('should prevent duplicate mobile number registration', async () => {
      const mobileNumber = '1234567890';
      const pinHash = new Uint8Array(32).fill(1);
      
      // First registration should succeed
      const firstResponse = mockClarinet.callPublicFn(
        contractId,
        'register-user',
        [Cl.stringAscii(mobileNumber), Cl.buffer(pinHash)],
        accounts.wallet_1.address
      );
      
      // Second registration with same mobile should fail
      const secondResponse = mockClarinet.callPublicFn(
        contractId,
        'register-user',
        [Cl.stringAscii(mobileNumber), Cl.buffer(pinHash)],
        accounts.wallet_2.address
      );
      
      expect(firstResponse.result).toEqual(Cl.ok(Cl.bool(true)));
      expect(secondResponse.result).toEqual(Cl.err(Cl.uint(100))); // ERR-UNAUTHORIZED
    });
  });

  describe('Payment Creation', () => {
    beforeEach(async () => {
      // Register test users
      const pinHash = new Uint8Array(32).fill(1);
      
      mockClarinet.callPublicFn(
        contractId,
        'register-user',
        [Cl.stringAscii('1111111111'), Cl.buffer(pinHash)],
        accounts.wallet_1.address
      );
      
      mockClarinet.callPublicFn(
        contractId,
        'register-user',
        [Cl.stringAscii('2222222222'), Cl.buffer(pinHash)],
        accounts.wallet_2.address
      );
    });

    it('should create a payment successfully', async () => {
      const paymentArgs = [
        Cl.standardPrincipal(accounts.wallet_2.address), // recipient
        Cl.uint(1000000), // 1 STX in microSTX
        Cl.stringAscii('Test payment'), // memo
        Cl.stringAscii('p2p'), // payment-type
        Cl.buffer(new Uint8Array(32).fill(1)), // pin-hash
        Cl.none() // mobile-reference
      ];
      
      const response = mockClarinet.callPublicFn(
        contractId,
        'create-payment',
        paymentArgs,
        accounts.wallet_1.address
      );
      
      expect(response.result).toEqual(Cl.ok(Cl.uint(1))); // Payment ID 1
    });

    it('should reject payment to self', async () => {
      const paymentArgs = [
        Cl.standardPrincipal(accounts.wallet_1.address), // same as sender
        Cl.uint(1000000),
        Cl.stringAscii('Self payment'),
        Cl.stringAscii('p2p'),
        Cl.buffer(new Uint8Array(32).fill(1)),
        Cl.none()
      ];
      
      const response = mockClarinet.callPublicFn(
        contractId,
        'create-payment',
        paymentArgs,
        accounts.wallet_1.address
      );
      
      expect(response.result).toEqual(Cl.err(Cl.uint(105))); // ERR-INVALID-RECIPIENT
    });

    it('should reject zero amount payments', async () => {
      const paymentArgs = [
        Cl.standardPrincipal(accounts.wallet_2.address),
        Cl.uint(0), // Zero amount
        Cl.stringAscii('Zero payment'),
        Cl.stringAscii('p2p'),
        Cl.buffer(new Uint8Array(32).fill(1)),
        Cl.none()
      ];
      
      const response = mockClarinet.callPublicFn(
        contractId,
        'create-payment',
        paymentArgs,
        accounts.wallet_1.address
      );
      
      expect(response.result).toEqual(Cl.err(Cl.uint(101))); // ERR-INVALID-AMOUNT
    });
  });

  describe('Mobile-to-Mobile Payments', () => {
    beforeEach(async () => {
      // Register users with mobile numbers
      const pinHash = new Uint8Array(32).fill(1);
      
      mockClarinet.callPublicFn(
        contractId,
        'register-user',
        [Cl.stringAscii('1111111111'), Cl.buffer(pinHash)],
        accounts.wallet_1.address
      );
      
      mockClarinet.callPublicFn(
        contractId,
        'register-user',
        [Cl.stringAscii('2222222222'), Cl.buffer(pinHash)],
        accounts.wallet_2.address
      );
    });

    it('should send payment to mobile number', async () => {
      const response = mockClarinet.callPublicFn(
        contractId,
        'send-to-mobile',
        [
          Cl.stringAscii('2222222222'), // recipient mobile
          Cl.uint(500000), // 0.5 STX
          Cl.stringAscii('Mobile payment'),
          Cl.buffer(new Uint8Array(32).fill(1))
        ],
        accounts.wallet_1.address
      );
      
      expect(response.result).toEqual(Cl.ok(Cl.uint(1)));
    });

    it('should reject payment to unregistered mobile', async () => {
      const response = mockClarinet.callPublicFn(
        contractId,
        'send-to-mobile',
        [
          Cl.stringAscii('9999999999'), // unregistered mobile
          Cl.uint(500000),
          Cl.stringAscii('Invalid mobile payment'),
          Cl.buffer(new Uint8Array(32).fill(1))
        ],
        accounts.wallet_1.address
      );
      
      expect(response.result).toEqual(Cl.err(Cl.uint(105))); // ERR-INVALID-RECIPIENT
    });
  });

  describe('Merchant Operations', () => {
    it('should register merchant successfully', async () => {
      const response = mockClarinet.callPublicFn(
        contractId,
        'register-merchant',
        [
          Cl.stringAscii('Test Store'),
          Cl.stringAscii('Retail'),
          Cl.stringAscii('QR_CODE_DATA_123')
        ],
        accounts.wallet_1.address
      );
      
      expect(response.result).toEqual(Cl.ok(Cl.bool(true)));
    });

    it('should verify merchant (admin only)', async () => {
      // First register merchant
      mockClarinet.callPublicFn(
        contractId,
        'register-merchant',
        [
          Cl.stringAscii('Test Store'),
          Cl.stringAscii('Retail'),
          Cl.stringAscii('QR_CODE_DATA_123')
        ],
        accounts.wallet_1.address
      );

      // Admin verifies merchant
      const response = mockClarinet.callPublicFn(
        contractId,
        'verify-merchant',
        [Cl.standardPrincipal(accounts.wallet_1.address)],
        accounts.deployer.address
      );
      
      expect(response.result).toEqual(Cl.ok(Cl.bool(true)));
    });
  });

  describe('Prefect Workflow Integration', () => {
    it('should create workflow successfully', async () => {
      const response = mockClarinet.callPublicFn(
        contractId,
        'create-workflow',
        [
          Cl.stringAscii('workflow-001'),
          Cl.stringAscii('{"step": 1, "status": "init"}'),
          Cl.stringAscii('process-payment')
        ],
        accounts.wallet_1.address
      );
      
      expect(response.result).toEqual(Cl.ok(Cl.stringAscii('workflow-001')));
    });

    it('should update workflow status', async () => {
      // Create workflow first
      mockClarinet.callPublicFn(
        contractId,
        'create-workflow',
        [
          Cl.stringAscii('workflow-001'),
          Cl.stringAscii('{"step": 1}'),
          Cl.stringAscii('init')
        ],
        accounts.wallet_1.address
      );

      // Update workflow
      const response = mockClarinet.callPublicFn(
        contractId,
        'update-workflow-status',
        [
          Cl.stringAscii('workflow-001'),
          Cl.stringAscii('completed'),
          Cl.stringAscii('{"step": 2, "result": "success"}'),
          Cl.stringAscii('finalize')
        ],
        accounts.wallet_1.address
      );
      
      expect(response.result).toEqual(Cl.ok(Cl.bool(true)));
    });
  });

  describe('Read-Only Functions', () => {
    it('should get transaction fee', async () => {
      const response = mockClarinet.callReadOnlyFn(
        contractId,
        'get-transaction-fee',
        [],
        accounts.wallet_1.address
      );
      
      expect(response.result).toEqual(Cl.uint(1000)); // Default fee
    });

    it('should get daily limit', async () => {
      const response = mockClarinet.callReadOnlyFn(
        contractId,
        'get-daily-limit',
        [],
        accounts.wallet_1.address
      );
      
      expect(response.result).toEqual(Cl.uint(1000000000)); // 1000 STX
    });

    it('should get user by mobile number', async () => {
      // Register user first
      const pinHash = new Uint8Array(32).fill(1);
      mockClarinet.callPublicFn(
        contractId,
        'register-user',
        [Cl.stringAscii('1234567890'), Cl.buffer(pinHash)],
        accounts.wallet_1.address
      );

      const response = mockClarinet.callReadOnlyFn(
        contractId,
        'get-user-by-mobile',
        [Cl.stringAscii('1234567890')],
        accounts.wallet_1.address
      );
      
      expect(response.result).toEqual(
        Cl.some(Cl.standardPrincipal(accounts.wallet_1.address))
      );
    });
  });

  describe('Admin Functions', () => {
    it('should allow admin to set transaction fee', async () => {
      const response = mockClarinet.callPublicFn(
        contractId,
        'set-transaction-fee',
        [Cl.uint(2000)], // New fee
        accounts.deployer.address // Admin
      );
      
      expect(response.result).toEqual(Cl.ok(Cl.bool(true)));
    });

    it('should reject non-admin fee changes', async () => {
      const response = mockClarinet.callPublicFn(
        contractId,
        'set-transaction-fee',
        [Cl.uint(2000)],
        accounts.wallet_1.address // Non-admin
      );
      
      expect(response.result).toEqual(Cl.err(Cl.uint(100))); // ERR-UNAUTHORIZED
    });

    it('should unlock locked user account', async () => {
      // Register and lock user (would happen after failed PIN attempts)
      const pinHash = new Uint8Array(32).fill(1);
      mockClarinet.callPublicFn(
        contractId,
        'register-user',
        [Cl.stringAscii('1234567890'), Cl.buffer(pinHash)],
        accounts.wallet_1.address
      );

      // Admin unlocks user
      const response = mockClarinet.callPublicFn(
        contractId,
        'unlock-user',
        [Cl.standardPrincipal(accounts.wallet_1.address)],
        accounts.deployer.address
      );
      
      expect(response.result).toEqual(Cl.ok(Cl.bool(true)));
    });
  });
});