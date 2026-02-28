// Ethers.js v5 acts as the bridge between our standard JavaScript environment 
// and the JSON-RPC interface of the Ethereum node (simulated by Remix).
const { ethers } = require("hardhat");

async function main() {
  console.log("Starting Decentralized Tutoring Escrow Simulation with Error Handling...\n");

  // getSigners() fetches the private keys injected by the Remix development environment.
  // We destructure an extra account (randomHacker) specifically to test our access control limits.
  const [admin, tutor, student, randomHacker] = await ethers.getSigners();
  
  // The ContractFactory is an abstraction used to deploy new smart contracts.
  // It requires the contract's ABI (Application Binary Interface) and compiled bytecode.
  const TutoringEscrow = await ethers.getContractFactory("TutoringEscrow");
  const escrow = await TutoringEscrow.deploy();
  
  // Wait for the deployment transaction to be mined into a block by the network.
  await escrow.deployed();
  console.log(`Contract deployed at: ${escrow.address}\n`);

  // The EVM does not understand decimals. It processes everything in wei (1 ETH = 10^18 wei).
  // ethers.utils.parseEther abstracts this math, preventing JavaScript floating-point errors.
  const sessionAmount = ethers.utils.parseEther("1.5"); 
  const subject = "ACT Math Prep"; 
  const credentialsHash = "QmYourIpfsHashHere123456789"; 

  console.log("========================================");
  console.log(" NEGATIVE TESTING (EXPECTED FAILURES)");
  console.log("========================================\n");
  // In a robust engineering pipeline, proving what the software *rejects* is just as 
  // important as proving what it accepts.

  // ----------------------------------------------------------------------
  // TEST 1: BOUNDARY CHECKING
  // ----------------------------------------------------------------------
  console.log("--> TEST 1: Attempting to create a session for 0 ETH...");
  try {
      // .connect(signer) alters the context of the transaction, setting msg.sender.
      await escrow.connect(tutor).createSession(student.address, 0, subject, credentialsHash);
      console.log("FAIL: Transaction should have reverted!");
  } catch (error) {
      // The smart contract intercepts the bad input and throws an explicit error string.
      console.log(`PASS: Transaction reverted successfully. Reason: ${error.reason || "Validation error"}\n`);
  }

  // Set up a baseline valid session to test further state changes
  console.log("--> Creating a valid session to test funding errors...");
  const createTx = await escrow.connect(tutor).createSession(student.address, sessionAmount, subject, credentialsHash);
  await createTx.wait(); // Pauses execution until the block is confirmed
  
  // ----------------------------------------------------------------------
  // TEST 2: FINANCIAL SANITIZATION
  // ----------------------------------------------------------------------
  console.log("--> TEST 2: Student attempts to underfund the session (1.0 ETH instead of 1.5 ETH)...");
  try {
      const badAmount = ethers.utils.parseEther("1.0");
      // We pass the ETH value inside an overrides object { value: ... }
      await escrow.connect(student).fundSession(1, { value: badAmount });
      console.log("FAIL: Transaction should have reverted!");
  } catch (error) {
      console.log(`PASS: Transaction reverted successfully. Reason: ${error.reason || "Finance error"}\n`);
  }

  // Progress the state machine forward legally to test the next barrier
  console.log("--> Funding the session correctly so it becomes active...");
  const fundTx = await escrow.connect(student).fundSession(1, { value: sessionAmount });
  await fundTx.wait();

  // ----------------------------------------------------------------------
  // TEST 3: ROLE-BASED ACCESS CONTROL (RBAC)
  // ----------------------------------------------------------------------
  console.log("--> TEST 3: Random user attempts to mark the session as complete...");
  try {
      // The randomHacker signer is completely unrelated to the session data structure.
      await escrow.connect(randomHacker).completeSession(1);
      console.log("FAIL: Transaction should have reverted!");
  } catch (error) {
      console.log(`PASS: Transaction reverted successfully. Reason: ${error.reason || "Auth error"}\n`);
  }

  console.log("========================================");
  console.log(" HAPPY PATH (FINISHING THE LIFECYCLE)");
  console.log("========================================\n");

  console.log("--> Tutor logs the session as finished...");
  await (await escrow.connect(tutor).completeSession(1)).wait();
  
  console.log("--> Student verifies the work and triggers the release of funds...");
  
  // We query the network directly for the tutor's exact balance before the final transaction.
  const tutorBalanceBefore = await ethers.provider.getBalance(tutor.address);
  
  await (await escrow.connect(student).approveAndReleaseFunds(1)).wait();
  
  const tutorBalanceAfter = await ethers.provider.getBalance(tutor.address);
  
  // Ethers v5 returns instances of BigNumber. We cannot use the native JS minus operator (-).
  // We must use the .sub() method provided by the BigNumber library to avoid precision loss.
  const earned = tutorBalanceAfter.sub(tutorBalanceBefore);
  
  // formatEther converts the 18-decimal wei output back into a human-readable 1.5 string.
  console.log(`Success! Tutor's wallet increased by: ${ethers.utils.formatEther(earned)} ETH`);
}

main().catch((error) => {
  console.error("Simulation script error:", error);
  process.exitCode = 1;
});