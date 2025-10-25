import { describe, expect, it, beforeEach } from "vitest";
import { Cl } from "@stacks/transactions";

const accounts = simnet.getAccounts();
const deployer = accounts.get("deployer")!;
const buyer = accounts.get("wallet_1")!;
const seller = accounts.get("wallet_2")!;
const arbitrator = accounts.get("wallet_3")!;
const contractName = "chain_escrow";

describe("Chain Escrow Contract Tests", () => {

  describe("Contract Initialization", () => {
    it("ensures simnet is well initialized", () => {
      expect(simnet.blockHeight).toBeDefined();
    });

    it("initializes with correct protocol fee (25 basis points = 0.25%)", () => {
      const { result } = simnet.callReadOnlyFn(
        contractName,
        "get-protocol-fee",
        [],
        deployer
      );
      expect(result).toBeUint(25);
    });

    it("initializes with zero collected fees", () => {
      const { result } = simnet.callReadOnlyFn(
        contractName,
        "get-collected-fees",
        [],
        deployer
      );
      expect(result).toBeUint(0);
    });
  });

  describe("Arbitrator Registration", () => {
    it("allows contract owner to register an arbitrator", () => {
      const { result } = simnet.callPublicFn(
        contractName,
        "register-arbitrator",
        [Cl.principal(arbitrator)],
        deployer
      );
      expect(result).toBeOk(Cl.bool(true));
    });

    it("verifies arbitrator is registered after registration", () => {
      simnet.callPublicFn(
        contractName,
        "register-arbitrator",
        [Cl.principal(arbitrator)],
        deployer
      );

      const { result } = simnet.callReadOnlyFn(
        contractName,
        "is-registered-arbitrator",
        [Cl.principal(arbitrator)],
        deployer
      );
      expect(result).toBeBool(true);
    });

    it("returns arbitrator info after registration", () => {
      simnet.callPublicFn(
        contractName,
        "register-arbitrator",
        [Cl.principal(arbitrator)],
        deployer
      );

      const { result } = simnet.callReadOnlyFn(
        contractName,
        "get-arbitrator-info",
        [Cl.principal(arbitrator)],
        deployer
      );
      expect(result).toBeSome(
        Cl.tuple({
          registered: Cl.bool(true),
          "total-cases": Cl.uint(0),
          "successful-resolutions": Cl.uint(0),
          "reputation-score": Cl.uint(100),
        })
      );
    });

    it("prevents non-owner from registering arbitrator", () => {
      const { result } = simnet.callPublicFn(
        contractName,
        "register-arbitrator",
        [Cl.principal(arbitrator)],
        buyer
      );
      expect(result).toBeErr(Cl.uint(100)); // ERR_UNAUTHORIZED
    });

    it("prevents registering contract owner as arbitrator", () => {
      const { result } = simnet.callPublicFn(
        contractName,
        "register-arbitrator",
        [Cl.principal(deployer)],
        deployer
      );
      expect(result).toBeErr(Cl.uint(100)); // ERR_UNAUTHORIZED
    });
  });

  describe("Escrow Creation", () => {
    beforeEach(() => {
      // Register arbitrator for tests that need it
      simnet.callPublicFn(
        contractName,
        "register-arbitrator",
        [Cl.principal(arbitrator)],
        deployer
      );
    });

    it("creates escrow without arbitrator and no milestones", () => {
      const amount = 1000000; // 1 STX in microSTX
      const { result } = simnet.callPublicFn(
        contractName,
        "create-escrow",
        [
          Cl.principal(seller),
          Cl.uint(amount),
          Cl.none(),
          Cl.list([]),
        ],
        buyer
      );
      expect(result).toBeOk(Cl.uint(1)); // First escrow ID
    });

    it("creates escrow with registered arbitrator", () => {
      const amount = 1000000;
      const { result } = simnet.callPublicFn(
        contractName,
        "create-escrow",
        [
          Cl.principal(seller),
          Cl.uint(amount),
          Cl.some(Cl.principal(arbitrator)),
          Cl.list([]),
        ],
        buyer
      );
      expect(result).toBeOk(Cl.uint(1));
    });

    it("creates escrow with milestones", () => {
      const amount = 3000000; // 3 STX
      const milestones = Cl.list([
        Cl.tuple({
          "milestone-id": Cl.uint(1),
          amount: Cl.uint(1000000),
          status: Cl.uint(0),
          description: Cl.stringAscii("Design phase"),
        }),
        Cl.tuple({
          "milestone-id": Cl.uint(2),
          amount: Cl.uint(2000000),
          status: Cl.uint(0),
          description: Cl.stringAscii("Development phase"),
        }),
      ]);

      const { result } = simnet.callPublicFn(
        contractName,
        "create-escrow",
        [
          Cl.principal(seller),
          Cl.uint(amount),
          Cl.none(),
          milestones,
        ],
        buyer
      );
      expect(result).toBeOk(Cl.uint(1));
    });

    it("retrieves created escrow details", () => {
      const amount = 1000000;
      simnet.callPublicFn(
        contractName,
        "create-escrow",
        [
          Cl.principal(seller),
          Cl.uint(amount),
          Cl.none(),
          Cl.list([]),
        ],
        buyer
      );

      const { result } = simnet.callReadOnlyFn(
        contractName,
        "get-escrow",
        [Cl.uint(1)],
        buyer
      );

      expect(result).toBeSome(
        Cl.tuple({
          buyer: Cl.principal(buyer),
          seller: Cl.principal(seller),
          arbitrator: Cl.none(),
          amount: Cl.uint(amount),
          status: Cl.uint(0), // Pending
          "created-at": Cl.uint(simnet.blockHeight),
          milestones: Cl.list([]),
        })
      );
    });

    it("prevents creating escrow with zero amount", () => {
      const { result } = simnet.callPublicFn(
        contractName,
        "create-escrow",
        [
          Cl.principal(seller),
          Cl.uint(0),
          Cl.none(),
          Cl.list([]),
        ],
        buyer
      );
      expect(result).toBeErr(Cl.uint(102)); // ERR_INVALID_AMOUNT
    });

    it("prevents buyer from being seller", () => {
      const { result } = simnet.callPublicFn(
        contractName,
        "create-escrow",
        [
          Cl.principal(buyer),
          Cl.uint(1000000),
          Cl.none(),
          Cl.list([]),
        ],
        buyer
      );
      expect(result).toBeErr(Cl.uint(102)); // ERR_INVALID_AMOUNT
    });

    it("prevents using unregistered arbitrator", () => {
      const unregisteredArbitrator = accounts.get("wallet_4")!;
      const { result } = simnet.callPublicFn(
        contractName,
        "create-escrow",
        [
          Cl.principal(seller),
          Cl.uint(1000000),
          Cl.some(Cl.principal(unregisteredArbitrator)),
          Cl.list([]),
        ],
        buyer
      );
      expect(result).toBeErr(Cl.uint(108)); // ERR_ARBITRATOR_NOT_REGISTERED
    });
  });

  describe("Delivery Confirmation", () => {
    beforeEach(() => {
      // Create a basic escrow
      simnet.callPublicFn(
        contractName,
        "create-escrow",
        [
          Cl.principal(seller),
          Cl.uint(1000000),
          Cl.none(),
          Cl.list([]),
        ],
        buyer
      );
    });

    it("allows buyer to confirm delivery", () => {
      const { result } = simnet.callPublicFn(
        contractName,
        "confirm-delivery",
        [Cl.uint(1), Cl.none()],
        buyer
      );
      expect(result).toBeOk(Cl.bool(true));
    });

    it("updates escrow status to Delivered after confirmation", () => {
      simnet.callPublicFn(
        contractName,
        "confirm-delivery",
        [Cl.uint(1), Cl.none()],
        buyer
      );

      const { result } = simnet.callReadOnlyFn(
        contractName,
        "get-escrow",
        [Cl.uint(1)],
        buyer
      );

      expect(result).toBeSome(
        Cl.tuple({
          buyer: Cl.principal(buyer),
          seller: Cl.principal(seller),
          arbitrator: Cl.none(),
          amount: Cl.uint(1000000),
          status: Cl.uint(1), // Delivered
          "created-at": Cl.uint(simnet.blockHeight - 1),
          milestones: Cl.list([]),
        })
      );
    });

    it("prevents seller from confirming delivery", () => {
      const { result } = simnet.callPublicFn(
        contractName,
        "confirm-delivery",
        [Cl.uint(1), Cl.none()],
        seller
      );
      expect(result).toBeErr(Cl.uint(100)); // ERR_UNAUTHORIZED
    });

    it("prevents confirming non-existent escrow", () => {
      const { result } = simnet.callPublicFn(
        contractName,
        "confirm-delivery",
        [Cl.uint(999), Cl.none()],
        buyer
      );
      expect(result).toBeErr(Cl.uint(101)); // ERR_ESCROW_NOT_FOUND
    });
  });

  describe("Seller Withdrawal", () => {
    beforeEach(() => {
      simnet.callPublicFn(
        contractName,
        "create-escrow",
        [
          Cl.principal(seller),
          Cl.uint(1000000),
          Cl.none(),
          Cl.list([]),
        ],
        buyer
      );
      simnet.callPublicFn(
        contractName,
        "confirm-delivery",
        [Cl.uint(1), Cl.none()],
        buyer
      );
    });

    it("allows seller to withdraw after delivery confirmation", () => {
      const { result } = simnet.callPublicFn(
        contractName,
        "withdraw-seller",
        [Cl.uint(1)],
        seller
      );
      expect(result).toBeOk(Cl.bool(true));
    });

    it("deducts protocol fee from seller withdrawal", () => {
      const escrowAmount = 1000000;
      const protocolFeeBps = 25; // 0.25%
      const expectedFee = Math.floor((escrowAmount * protocolFeeBps) / 10000);

      simnet.callPublicFn(
        contractName,
        "withdraw-seller",
        [Cl.uint(1)],
        seller
      );

      const { result } = simnet.callReadOnlyFn(
        contractName,
        "get-collected-fees",
        [],
        deployer
      );
      expect(result).toBeUint(expectedFee);
    });

    it("updates escrow status to Completed after withdrawal", () => {
      simnet.callPublicFn(
        contractName,
        "withdraw-seller",
        [Cl.uint(1)],
        seller
      );

      const { result } = simnet.callReadOnlyFn(
        contractName,
        "get-escrow",
        [Cl.uint(1)],
        seller
      );

      expect(result).toBeSome(
        Cl.tuple({
          buyer: Cl.principal(buyer),
          seller: Cl.principal(seller),
          arbitrator: Cl.none(),
          amount: Cl.uint(1000000),
          status: Cl.uint(5), // Completed
          "created-at": Cl.uint(simnet.blockHeight - 2),
          milestones: Cl.list([]),
        })
      );
    });
  });

  describe("Dispute Resolution", () => {
    beforeEach(() => {
      simnet.callPublicFn(
        contractName,
        "register-arbitrator",
        [Cl.principal(arbitrator)],
        deployer
      );
      simnet.callPublicFn(
        contractName,
        "create-escrow",
        [
          Cl.principal(seller),
          Cl.uint(1000000),
          Cl.some(Cl.principal(arbitrator)),
          Cl.list([]),
        ],
        buyer
      );
    });

    it("allows buyer to raise dispute", () => {
      const { result } = simnet.callPublicFn(
        contractName,
        "raise-dispute",
        [Cl.uint(1), Cl.none()],
        buyer
      );
      expect(result).toBeOk(Cl.bool(true));
    });

    it("allows seller to raise dispute", () => {
      const { result } = simnet.callPublicFn(
        contractName,
        "raise-dispute",
        [Cl.uint(1), Cl.none()],
        seller
      );
      expect(result).toBeOk(Cl.bool(true));
    });

    it("updates escrow status to Disputed", () => {
      simnet.callPublicFn(
        contractName,
        "raise-dispute",
        [Cl.uint(1), Cl.none()],
        buyer
      );

      const { result } = simnet.callReadOnlyFn(
        contractName,
        "get-escrow",
        [Cl.uint(1)],
        buyer
      );

      expect(result).toBeSome(
        Cl.tuple({
          buyer: Cl.principal(buyer),
          seller: Cl.principal(seller),
          arbitrator: Cl.some(Cl.principal(arbitrator)),
          amount: Cl.uint(1000000),
          status: Cl.uint(2), // Disputed
          "created-at": Cl.uint(simnet.blockHeight - 1),
          milestones: Cl.list([]),
        })
      );
    });

    it("allows arbitrator to resolve dispute in favor of seller", () => {
      simnet.callPublicFn(
        contractName,
        "raise-dispute",
        [Cl.uint(1), Cl.none()],
        buyer
      );

      const { result } = simnet.callPublicFn(
        contractName,
        "resolve-dispute",
        [Cl.uint(1), Cl.bool(true), Cl.none()], // true = seller wins
        arbitrator
      );
      expect(result).toBeOk(Cl.bool(true));
    });

    it("allows arbitrator to resolve dispute in favor of buyer", () => {
      simnet.callPublicFn(
        contractName,
        "raise-dispute",
        [Cl.uint(1), Cl.none()],
        buyer
      );

      const { result } = simnet.callPublicFn(
        contractName,
        "resolve-dispute",
        [Cl.uint(1), Cl.bool(false), Cl.none()], // false = buyer wins
        arbitrator
      );
      expect(result).toBeOk(Cl.bool(true));
    });

    it("prevents non-arbitrator from resolving dispute", () => {
      simnet.callPublicFn(
        contractName,
        "raise-dispute",
        [Cl.uint(1), Cl.none()],
        buyer
      );

      const { result } = simnet.callPublicFn(
        contractName,
        "resolve-dispute",
        [Cl.uint(1), Cl.bool(true), Cl.none()],
        buyer
      );
      expect(result).toBeErr(Cl.uint(100)); // ERR_UNAUTHORIZED
    });

    it("updates arbitrator reputation after resolution", () => {
      simnet.callPublicFn(
        contractName,
        "raise-dispute",
        [Cl.uint(1), Cl.none()],
        buyer
      );

      simnet.callPublicFn(
        contractName,
        "resolve-dispute",
        [Cl.uint(1), Cl.bool(true), Cl.none()],
        arbitrator
      );

      const { result } = simnet.callReadOnlyFn(
        contractName,
        "get-arbitrator-info",
        [Cl.principal(arbitrator)],
        deployer
      );

      expect(result).toBeSome(
        Cl.tuple({
          registered: Cl.bool(true),
          "total-cases": Cl.uint(1),
          "successful-resolutions": Cl.uint(1),
          "reputation-score": Cl.uint(100),
        })
      );
    });
  });

  describe("Protocol Fee Management", () => {
    it("allows owner to update protocol fee", () => {
      const { result } = simnet.callPublicFn(
        contractName,
        "set-protocol-fee",
        [Cl.uint(50)], // 0.5%
        deployer
      );
      expect(result).toBeOk(Cl.bool(true));
    });

    it("prevents setting fee above 10%", () => {
      const { result } = simnet.callPublicFn(
        contractName,
        "set-protocol-fee",
        [Cl.uint(1001)], // 10.01%
        deployer
      );
      expect(result).toBeErr(Cl.uint(102)); // ERR_INVALID_AMOUNT
    });

    it("prevents non-owner from updating fee", () => {
      const { result } = simnet.callPublicFn(
        contractName,
        "set-protocol-fee",
        [Cl.uint(50)],
        buyer
      );
      expect(result).toBeErr(Cl.uint(100)); // ERR_UNAUTHORIZED
    });

    it("allows owner to withdraw collected fees", () => {
      // Create and complete an escrow to generate fees
      simnet.callPublicFn(
        contractName,
        "create-escrow",
        [Cl.principal(seller), Cl.uint(1000000), Cl.none(), Cl.list([])],
        buyer
      );
      simnet.callPublicFn(
        contractName,
        "confirm-delivery",
        [Cl.uint(1), Cl.none()],
        buyer
      );
      simnet.callPublicFn(
        contractName,
        "withdraw-seller",
        [Cl.uint(1)],
        seller
      );

      const { result } = simnet.callPublicFn(
        contractName,
        "withdraw-protocol-fees",
        [],
        deployer
      );
      // Protocol fee: 1000000 * 25 / 10000 = 2500
      expect(result).toBeOk(Cl.uint(2500));
    });

    it("prevents non-owner from withdrawing fees", () => {
      const { result } = simnet.callPublicFn(
        contractName,
        "withdraw-protocol-fees",
        [],
        buyer
      );
      expect(result).toBeErr(Cl.uint(100)); // ERR_UNAUTHORIZED
    });
  });
});
