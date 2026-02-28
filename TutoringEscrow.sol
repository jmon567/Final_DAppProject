// SPDX-License-Identifier: MIT

pragma solidity ^0.8.0;

/**
 * @title Decentralized Tutoring Escrow
 * @notice Manages secure holding and release of funds with strict input validation.
 * @dev Architecture prioritizes the Checks-Effects-Interactions (CEI) pattern to 
 * neutralize reentrancy attacks
 */
contract TutoringEscrow {
    
    // STORAGE: State variables are permanently stored on the blockchain.
    // Reading/writing to storage is the most gas-intensive operation in the EVM.
    address public admin;

    // STATE MACHINE: Enums are stored as uint8 under the hood (0, 1, 2...).
    // Explicit state transitions prevent logical bypasses (e.g., withdrawing before funding).
    enum SessionState { Created, Funded, Completed, Approved, Disputed, Resolved }

    // STRUCT PACKING: While not heavily optimized here, in production, variables 
    // smaller than 32 bytes (like uint96) can be packed together into a single 
    // storage slot to save massive amounts of gas. 
    struct Session {
        uint256 sessionId;
        address payable tutor; // 'payable' allows the EVM to route native ETH to this address
        address student;
        uint256 amount;
        string subject; // e.g., "ACT Math Prep" or "Reading Comprehension"
        string credentialsHash; // Off-chain reference pointer (IPFS CID)
        SessionState state;
    }

    // A mapping acts like a hash table. It provides O(1) lookup time for sessions.
    uint256 public sessionCounter;
    mapping(uint256 => Session) public sessions;

    // EVENTS: These do not cost storage gas. They use "LOG" opcodes to write data 
    // to the blockchain receipt tree. Frontends (like a React Native app) listen 
    // to these logs to update the UI without constantly querying the blockchain.
    event SessionCreated(uint256 indexed sessionId, address tutor, address student, uint256 amount);
    event SessionFunded(uint256 indexed sessionId);
    event SessionCompleted(uint256 indexed sessionId);
    event FundsReleased(uint256 indexed sessionId, address tutor, uint256 amount);

    // ==========================================
    // MODIFIERS: Reusable logic injected before function execution
    // ==========================================
    
    // Boundary check to prevent calling functions on a session that hasn't been instantiated.
    modifier validSession(uint256 _sessionId) {
        require(_sessionId > 0 && _sessionId <= sessionCounter, "Validation: Session does not exist.");
        _; // The special '_' symbol tells the EVM where to insert the modified function's body.
    }

    // Access control. Compares the cryptographic signer of the transaction (msg.sender) 
    // against the address stored in the state.
    modifier onlyStudent(uint256 _sessionId) {
        require(msg.sender == sessions[_sessionId].student, "Auth: Only the student can call this.");
        _;
    }

    modifier onlyTutor(uint256 _sessionId) {
        require(msg.sender == sessions[_sessionId].tutor, "Auth: Only the tutor can call this.");
        _;
    }

    modifier inState(uint256 _sessionId, SessionState _state) {
        require(sessions[_sessionId].state == _state, "State: Invalid state for this action.");
        _;
    }

    constructor() {
        admin = msg.sender; // The account that deploys the contract becomes the admin
    }

    /**
     * @notice Initializes a tutoring agreement.
     * @dev Strings are passed as 'memory' (temporary execution data) rather than 'calldata' 
     * because 'calldata' is read-only, and we need to copy this data into contract 'storage'.
     */
    function createSession(address _student, uint256 _amount, string memory _subject, string memory _credentialsHash) public {
        
        // INPUT SANITIZATION: Web3 contracts are public APIs. We cannot trust frontend validation.
        // address(0) is the "burn" address. Preventing its use stops accidentally lost sessions.
        require(_student != address(0), "Validation: Student address cannot be the zero address.");
        require(_student != msg.sender, "Validation: Tutor cannot be their own student.");
        require(_amount > 0, "Validation: Session amount must be greater than 0.");
        
        // Casting strings to bytes allows us to check their length, as Solidity cannot 
        // natively check string length.
        require(bytes(_subject).length > 0, "Validation: Subject cannot be empty.");

        sessionCounter++;
        
        sessions[sessionCounter] = Session({
            sessionId: sessionCounter,
            tutor: payable(msg.sender), // Implicitly trusts the caller as the service provider
            student: _student,
            amount: _amount,
            subject: _subject,
            credentialsHash: _credentialsHash,
            state: SessionState.Created
        });

        emit SessionCreated(sessionCounter, msg.sender, _student, _amount);
    }

    /**
     * @notice Locks student funds into the contract's balance.
     * @dev 'msg.value' is a global variable containing the amount of wei sent with the transaction.
     */
    function fundSession(uint256 _sessionId) public payable validSession(_sessionId) onlyStudent(_sessionId) inState(_sessionId, SessionState.Created) {
        // Strict equality check. If a student tries to send 1.49 ETH instead of 1.5 ETH, 
        // the transaction reverts, refunding their gas and leaving the state unchanged.
        require(msg.value == sessions[_sessionId].amount, "Finance: Exact funding amount required.");
        
        sessions[_sessionId].state = SessionState.Funded;
        emit SessionFunded(_sessionId);
    }

    function completeSession(uint256 _sessionId) public validSession(_sessionId) onlyTutor(_sessionId) inState(_sessionId, SessionState.Funded) {
        sessions[_sessionId].state = SessionState.Completed;
        emit SessionCompleted(_sessionId);
    }

    /**
     * @notice Finalizes the agreement and disperses the locked ETH.
     */
    function approveAndReleaseFunds(uint256 _sessionId) public validSession(_sessionId) onlyStudent(_sessionId) inState(_sessionId, SessionState.Completed) {
        // We use the 'storage' keyword to create a pointer to the existing mapping.
        // Modifying this local variable directly modifies the blockchain state.
        Session storage session = sessions[_sessionId];
        
        // EFFECTS (State updates before transferring funds)
        session.state = SessionState.Approved; 
        uint256 payment = session.amount;
        
        // We zero out the amount. If a malicious tutor attempts a reentrancy attack 
        // and calls this function a second time before the first execution finishes, 
        // 'payment' will be 0, preventing a double-spend.
        session.amount = 0; 
        
        // INTERACTIONS (External calls)
        // .call is a low-level opcode. It forwards all remaining gas and returns a boolean 
        // indicating success or failure, rather than hard-crashing the contract on failure.
        (bool success, ) = session.tutor.call{value: payment}("");
        require(success, "Finance: ETH Transfer failed.");

        emit FundsReleased(_sessionId, session.tutor, payment);
    }
}