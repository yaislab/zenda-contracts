// SPDX-License-Identifier: MIT
pragma solidity ^0.8.19;

import "@openzeppelin/contracts/security/ReentrancyGuard.sol";
import "@openzeppelin/contracts/access/Ownable.sol";
import "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import "@openzeppelin/contracts/utils/Counters.sol";

/**
 * @title ZendaEscrow
 * @dev Contrato de escrow para remesas en Zenda
 * @author Zenda Team
 */
contract ZendaEscrow is ReentrancyGuard, Ownable {
    using Counters for Counters.Counter;
    
    struct Escrow {
        uint256 id;
        address sender;
        address recipient;
        uint256 amount;
        address token;
        string currency;
        string description;
        EscrowStatus status;
        uint256 createdAt;
        uint256 expiresAt;
        uint256 fee;
    }
    
    enum EscrowStatus {
        Pending,
        Funded,
        Released,
        Refunded,
        Disputed,
        Expired
    }
    
    // Variables de estado
    Counters.Counter private _escrowIds;
    
    mapping(uint256 => Escrow) public escrows;
    mapping(address => uint256[]) public userEscrows;
    mapping(address => uint256) public userBalances;
    
    // Configuración
    uint256 public feePercentage = 100; // 1% (100 basis points)
    uint256 public minAmount = 1 ether;
    uint256 public maxAmount = 100000 ether;
    uint256 public expirationTime = 7 days;
    
    // Eventos
    event EscrowCreated(
        uint256 indexed id,
        address indexed sender,
        address indexed recipient,
        uint256 amount,
        string currency
    );
    
    event EscrowFunded(
        uint256 indexed id,
        address indexed sender,
        uint256 amount
    );
    
    event EscrowReleased(
        uint256 indexed id,
        address indexed recipient,
        uint256 amount
    );
    
    event EscrowRefunded(
        uint256 indexed id,
        address indexed sender,
        uint256 amount
    );
    
    event EscrowDisputed(
        uint256 indexed id,
        address indexed disputer,
        string reason
    );
    
    event FeeUpdated(uint256 newFeePercentage);
    event LimitsUpdated(uint256 newMinAmount, uint256 newMaxAmount);
    
    // Modificadores
    modifier onlyEscrowParticipant(uint256 escrowId) {
        Escrow storage escrow = escrows[escrowId];
        require(
            msg.sender == escrow.sender || msg.sender == escrow.recipient,
            "Not escrow participant"
        );
        _;
    }
    
    modifier escrowExists(uint256 escrowId) {
        require(escrowId > 0 && escrowId <= _escrowIds.current(), "Escrow does not exist");
        _;
    }
    
    modifier escrowNotExpired(uint256 escrowId) {
        require(block.timestamp < escrows[escrowId].expiresAt, "Escrow expired");
        _;
    }
    
    constructor() {
        _escrowIds.increment(); // Empezar desde 1
    }
    
    /**
     * @dev Crear un nuevo escrow
     */
    function createEscrow(
        address recipient,
        address token,
        string memory currency,
        string memory description
    ) external {
        require(recipient != address(0), "Invalid recipient");
        require(recipient != msg.sender, "Cannot escrow to self");
        
        uint256 escrowId = _escrowIds.current();
        uint256 fee = calculateFee(0); // Fee se calcula cuando se funda
        
        escrows[escrowId] = Escrow({
            id: escrowId,
            sender: msg.sender,
            recipient: recipient,
            amount: 0,
            token: token,
            currency: currency,
            description: description,
            status: EscrowStatus.Pending,
            createdAt: block.timestamp,
            expiresAt: block.timestamp + expirationTime,
            fee: fee
        });
        
        userEscrows[msg.sender].push(escrowId);
        userEscrows[recipient].push(escrowId);
        
        emit EscrowCreated(escrowId, msg.sender, recipient, 0, currency);
        
        _escrowIds.increment();
    }
    
    /**
     * @dev Fundar un escrow con ETH
     */
    function fundEscrow(uint256 escrowId) external payable escrowExists(escrowId) escrowNotExpired(escrowId) {
        Escrow storage escrow = escrows[escrowId];
        require(msg.sender == escrow.sender, "Only sender can fund");
        require(escrow.status == EscrowStatus.Pending, "Escrow not pending");
        require(msg.value >= minAmount, "Amount below minimum");
        require(msg.value <= maxAmount, "Amount above maximum");
        
        uint256 fee = calculateFee(msg.value);
        require(msg.value >= fee, "Insufficient amount for fees");
        
        escrow.amount = msg.value - fee;
        escrow.fee = fee;
        escrow.status = EscrowStatus.Funded;
        
        emit EscrowFunded(escrowId, msg.sender, escrow.amount);
    }
    
    /**
     * @dev Fundar un escrow con tokens ERC20
     */
    function fundEscrowWithToken(
        uint256 escrowId,
        uint256 amount
    ) external escrowExists(escrowId) escrowNotExpired(escrowId) {
        Escrow storage escrow = escrows[escrowId];
        require(msg.sender == escrow.sender, "Only sender can fund");
        require(escrow.status == EscrowStatus.Pending, "Escrow not pending");
        require(amount >= minAmount, "Amount below minimum");
        require(amount <= maxAmount, "Amount above maximum");
        require(escrow.token != address(0), "ETH escrow only");
        
        uint256 fee = calculateFee(amount);
        uint256 totalAmount = amount + fee;
        
        IERC20 token = IERC20(escrow.token);
        require(token.transferFrom(msg.sender, address(this), totalAmount), "Token transfer failed");
        
        escrow.amount = amount;
        escrow.fee = fee;
        escrow.status = EscrowStatus.Funded;
        
        emit EscrowFunded(escrowId, msg.sender, escrow.amount);
    }
    
    /**
     * @dev Liberar fondos del escrow (solo destinatario)
     */
    function releaseEscrow(uint256 escrowId) external nonReentrant escrowExists(escrowId) {
        Escrow storage escrow = escrows[escrowId];
        require(msg.sender == escrow.recipient, "Only recipient can release");
        require(escrow.status == EscrowStatus.Funded, "Escrow not funded");
        
        escrow.status = EscrowStatus.Released;
        
        if (escrow.token == address(0)) {
            // ETH
            (bool success, ) = payable(escrow.recipient).call{value: escrow.amount}("");
            require(success, "ETH transfer failed");
        } else {
            // ERC20
            IERC20 token = IERC20(escrow.token);
            require(token.transfer(escrow.recipient, escrow.amount), "Token transfer failed");
        }
        
        emit EscrowReleased(escrowId, escrow.recipient, escrow.amount);
    }
    
    /**
     * @dev Reembolsar fondos del escrow (solo remitente)
     */
    function refundEscrow(uint256 escrowId) external nonReentrant escrowExists(escrowId) {
        Escrow storage escrow = escrows[escrowId];
        require(msg.sender == escrow.sender, "Only sender can refund");
        require(escrow.status == EscrowStatus.Funded, "Escrow not funded");
        
        escrow.status = EscrowStatus.Refunded;
        
        if (escrow.token == address(0)) {
            // ETH
            (bool success, ) = payable(escrow.sender).call{value: escrow.amount}("");
            require(success, "ETH transfer failed");
        } else {
            // ERC20
            IERC20 token = IERC20(escrow.token);
            require(token.transfer(escrow.sender, escrow.amount), "Token transfer failed");
        }
        
        emit EscrowRefunded(escrowId, escrow.sender, escrow.amount);
    }
    
    /**
     * @dev Disputar escrow (cualquier participante)
     */
    function disputeEscrow(uint256 escrowId, string memory reason) external onlyEscrowParticipant(escrowId) {
        Escrow storage escrow = escrows[escrowId];
        require(escrow.status == EscrowStatus.Funded, "Escrow not funded");
        
        escrow.status = EscrowStatus.Disputed;
        
        emit EscrowDisputed(escrowId, msg.sender, reason);
    }
    
    /**
     * @dev Resolver disputa (solo owner)
     */
    function resolveDispute(
        uint256 escrowId,
        bool releaseToRecipient
    ) external onlyOwner escrowExists(escrowId) {
        Escrow storage escrow = escrows[escrowId];
        require(escrow.status == EscrowStatus.Disputed, "Escrow not disputed");
        
        if (releaseToRecipient) {
            escrow.status = EscrowStatus.Released;
            
            if (escrow.token == address(0)) {
                (bool success, ) = payable(escrow.recipient).call{value: escrow.amount}("");
                require(success, "ETH transfer failed");
            } else {
                IERC20 token = IERC20(escrow.token);
                require(token.transfer(escrow.recipient, escrow.amount), "Token transfer failed");
            }
            
            emit EscrowReleased(escrowId, escrow.recipient, escrow.amount);
        } else {
            escrow.status = EscrowStatus.Refunded;
            
            if (escrow.token == address(0)) {
                (bool success, ) = payable(escrow.sender).call{value: escrow.amount}("");
                require(success, "ETH transfer failed");
            } else {
                IERC20 token = IERC20(escrow.token);
                require(token.transfer(escrow.sender, escrow.amount), "Token transfer failed");
            }
            
            emit EscrowRefunded(escrowId, escrow.sender, escrow.amount);
        }
    }
    
    /**
     * @dev Obtener información del escrow
     */
    function getEscrow(uint256 escrowId) external view returns (Escrow memory) {
        require(escrowId > 0 && escrowId <= _escrowIds.current(), "Escrow does not exist");
        return escrows[escrowId];
    }
    
    /**
     * @dev Obtener escrows de un usuario
     */
    function getUserEscrows(address user) external view returns (uint256[] memory) {
        return userEscrows[user];
    }
    
    /**
     * @dev Calcular comisión
     */
    function calculateFee(uint256 amount) public view returns (uint256) {
        return (amount * feePercentage) / 10000;
    }
    
    /**
     * @dev Actualizar configuración de comisiones
     */
    function updateFee(uint256 newFeePercentage) external onlyOwner {
        require(newFeePercentage <= 1000, "Fee percentage too high"); // Máximo 10%
        feePercentage = newFeePercentage;
        
        emit FeeUpdated(newFeePercentage);
    }
    
    /**
     * @dev Actualizar límites
     */
    function updateLimits(uint256 newMinAmount, uint256 newMaxAmount) external onlyOwner {
        require(newMinAmount < newMaxAmount, "Invalid limits");
        minAmount = newMinAmount;
        maxAmount = newMaxAmount;
        
        emit LimitsUpdated(newMinAmount, newMaxAmount);
    }
    
    /**
     * @dev Retirar comisiones acumuladas
     */
    function withdrawFees() external onlyOwner {
        uint256 balance = address(this).balance;
        require(balance > 0, "No fees to withdraw");
        
        (bool success, ) = payable(owner()).call{value: balance}("");
        require(success, "Withdrawal failed");
    }
    
    /**
     * @dev Obtener estadísticas del contrato
     */
    function getContractStats() external view returns (
        uint256 totalEscrows,
        uint256 totalVolume,
        uint256 totalFees
    ) {
        totalEscrows = _escrowIds.current() - 1;
        totalVolume = address(this).balance;
        totalFees = totalVolume; // Simplificado para este ejemplo
    }
    
    // Función de emergencia para recuperar fondos
    function emergencyWithdraw() external onlyOwner {
        uint256 balance = address(this).balance;
        require(balance > 0, "No funds to withdraw");
        
        (bool success, ) = payable(owner()).call{value: balance}("");
        require(success, "Emergency withdrawal failed");
    }
    
    // Función para recibir ETH
    receive() external payable {}
} 