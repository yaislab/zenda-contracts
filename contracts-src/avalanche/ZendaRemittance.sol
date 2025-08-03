// SPDX-License-Identifier: MIT
pragma solidity ^0.8.19;

import "@openzeppelin/contracts/security/ReentrancyGuard.sol";
import "@openzeppelin/contracts/access/Ownable.sol";
import "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import "@openzeppelin/contracts/utils/Counters.sol";

/**
 * @title ZendaRemittance
 * @dev Smart contract para manejo de remesas en Zenda
 * @author Zenda Team
 */
contract ZendaRemittance is ReentrancyGuard, Ownable {
    using Counters for Counters.Counter;
    
    // Estructuras de datos
    struct Remittance {
        uint256 id;
        address sender;
        string recipientName;
        string recipientPhone;
        string recipientCountry;
        uint256 amount;
        string currency;
        string message;
        string withdrawalCode;
        RemittanceStatus status;
        uint256 fee;
        uint256 total;
        uint256 createdAt;
        uint256 expiresAt;
    }
    
    struct User {
        string name;
        string email;
        string phone;
        string country;
        bool isActive;
        uint256 totalSent;
        uint256 totalReceived;
        uint256 createdAt;
    }
    
    enum RemittanceStatus {
        Pending,
        Confirmed,
        Completed,
        Cancelled,
        Expired
    }
    
    // Variables de estado
    Counters.Counter private _remittanceIds;
    Counters.Counter private _userIds;
    
    mapping(uint256 => Remittance) public remittances;
    mapping(address => User) public users;
    mapping(string => uint256) public withdrawalCodeToRemittance;
    mapping(address => uint256[]) public userRemittances;
    
    // Configuración
    uint256 public feePercentage = 200; // 2% (200 basis points)
    uint256 public flatFee = 1 ether; // $1 USD
    uint256 public minAmount = 10 ether; // $10 USD
    uint256 public maxAmount = 10000 ether; // $10,000 USD
    uint256 public expirationTime = 30 days;
    
    // Eventos
    event RemittanceCreated(
        uint256 indexed id,
        address indexed sender,
        string recipientName,
        uint256 amount,
        string currency,
        string withdrawalCode
    );
    
    event RemittanceConfirmed(
        uint256 indexed id,
        address indexed recipient,
        uint256 amount
    );
    
    event RemittanceCompleted(
        uint256 indexed id,
        address indexed recipient,
        uint256 amount
    );
    
    event RemittanceCancelled(
        uint256 indexed id,
        address indexed sender,
        uint256 refundAmount
    );
    
    event UserRegistered(
        address indexed userAddress,
        string name,
        string email
    );
    
    event FeeUpdated(uint256 newFeePercentage, uint256 newFlatFee);
    event LimitsUpdated(uint256 newMinAmount, uint256 newMaxAmount);
    
    // Modificadores
    modifier onlyRegisteredUser() {
        require(users[msg.sender].isActive, "User not registered");
        _;
    }
    
    modifier onlyRemittanceOwner(uint256 remittanceId) {
        require(remittances[remittanceId].sender == msg.sender, "Not remittance owner");
        _;
    }
    
    modifier remittanceExists(uint256 remittanceId) {
        require(remittanceId > 0 && remittanceId <= _remittanceIds.current(), "Remittance does not exist");
        _;
    }
    
    modifier remittanceNotExpired(uint256 remittanceId) {
        require(block.timestamp < remittances[remittanceId].expiresAt, "Remittance expired");
        _;
    }
    
    constructor() {
        _remittanceIds.increment(); // Empezar desde 1
    }
    
    /**
     * @dev Registrar un nuevo usuario
     */
    function registerUser(
        string memory name,
        string memory email,
        string memory phone,
        string memory country
    ) external {
        require(bytes(name).length > 0, "Name is required");
        require(bytes(email).length > 0, "Email is required");
        
        users[msg.sender] = User({
            name: name,
            email: email,
            phone: phone,
            country: country,
            isActive: true,
            totalSent: 0,
            totalReceived: 0,
            createdAt: block.timestamp
        });
        
        emit UserRegistered(msg.sender, name, email);
    }
    
    /**
     * @dev Crear una nueva remesa
     */
    function createRemittance(
        string memory recipientName,
        string memory recipientPhone,
        string memory recipientCountry,
        string memory currency,
        string memory message
    ) external payable onlyRegisteredUser {
        require(msg.value >= minAmount, "Amount below minimum");
        require(msg.value <= maxAmount, "Amount above maximum");
        require(bytes(recipientName).length > 0, "Recipient name required");
        require(bytes(recipientPhone).length > 0, "Recipient phone required");
        
        uint256 fee = calculateFee(msg.value);
        uint256 total = msg.value + fee;
        
        require(msg.value >= total, "Insufficient amount for fees");
        
        uint256 remittanceId = _remittanceIds.current();
        string memory withdrawalCode = generateWithdrawalCode(remittanceId);
        
        remittances[remittanceId] = Remittance({
            id: remittanceId,
            sender: msg.sender,
            recipientName: recipientName,
            recipientPhone: recipientPhone,
            recipientCountry: recipientCountry,
            amount: msg.value,
            currency: currency,
            message: message,
            withdrawalCode: withdrawalCode,
            status: RemittanceStatus.Pending,
            fee: fee,
            total: total,
            createdAt: block.timestamp,
            expiresAt: block.timestamp + expirationTime
        });
        
        withdrawalCodeToRemittance[withdrawalCode] = remittanceId;
        userRemittances[msg.sender].push(remittanceId);
        
        users[msg.sender].totalSent += msg.value;
        
        emit RemittanceCreated(
            remittanceId,
            msg.sender,
            recipientName,
            msg.value,
            currency,
            withdrawalCode
        );
        
        _remittanceIds.increment();
    }
    
    /**
     * @dev Confirmar una remesa con código de retiro
     */
    function confirmRemittance(string memory withdrawalCode) external nonReentrant {
        uint256 remittanceId = withdrawalCodeToRemittance[withdrawalCode];
        require(remittanceId > 0, "Invalid withdrawal code");
        
        Remittance storage remittance = remittances[remittanceId];
        require(remittance.status == RemittanceStatus.Pending, "Remittance not pending");
        require(block.timestamp < remittance.expiresAt, "Remittance expired");
        
        remittance.status = RemittanceStatus.Confirmed;
        
        // Transferir fondos al destinatario
        (bool success, ) = payable(msg.sender).call{value: remittance.amount}("");
        require(success, "Transfer failed");
        
        emit RemittanceConfirmed(remittanceId, msg.sender, remittance.amount);
    }
    
    /**
     * @dev Completar una remesa (solo owner)
     */
    function completeRemittance(uint256 remittanceId) external onlyOwner remittanceExists(remittanceId) {
        Remittance storage remittance = remittances[remittanceId];
        require(remittance.status == RemittanceStatus.Confirmed, "Remittance not confirmed");
        
        remittance.status = RemittanceStatus.Completed;
        
        emit RemittanceCompleted(remittanceId, msg.sender, remittance.amount);
    }
    
    /**
     * @dev Cancelar una remesa (solo remitente)
     */
    function cancelRemittance(uint256 remittanceId) external onlyRemittanceOwner(remittanceId) remittanceNotExpired(remittanceId) {
        Remittance storage remittance = remittances[remittanceId];
        require(remittance.status == RemittanceStatus.Pending, "Remittance not pending");
        
        remittance.status = RemittanceStatus.Cancelled;
        
        // Devolver fondos al remitente
        uint256 refundAmount = remittance.amount;
        users[msg.sender].totalSent -= refundAmount;
        
        (bool success, ) = payable(msg.sender).call{value: refundAmount}("");
        require(success, "Refund failed");
        
        emit RemittanceCancelled(remittanceId, msg.sender, refundAmount);
    }
    
    /**
     * @dev Obtener información de una remesa
     */
    function getRemittance(uint256 remittanceId) external view returns (Remittance memory) {
        require(remittanceId > 0 && remittanceId <= _remittanceIds.current(), "Remittance does not exist");
        return remittances[remittanceId];
    }
    
    /**
     * @dev Obtener remesas de un usuario
     */
    function getUserRemittances(address user) external view returns (uint256[] memory) {
        return userRemittances[user];
    }
    
    /**
     * @dev Obtener información de usuario
     */
    function getUser(address user) external view returns (User memory) {
        return users[user];
    }
    
    /**
     * @dev Calcular comisión
     */
    function calculateFee(uint256 amount) public view returns (uint256) {
        return (amount * feePercentage / 10000) + flatFee;
    }
    
    /**
     * @dev Generar código de retiro
     */
    function generateWithdrawalCode(uint256 remittanceId) internal pure returns (string memory) {
        // Generar código de 6 caracteres basado en el ID
        bytes memory chars = "ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789";
        bytes memory code = new bytes(6);
        
        for (uint i = 0; i < 6; i++) {
            code[i] = chars[uint8(uint256(keccak256(abi.encodePacked(remittanceId, i)))) % chars.length];
        }
        
        return string(code);
    }
    
    /**
     * @dev Actualizar configuración de comisiones (solo owner)
     */
    function updateFees(uint256 newFeePercentage, uint256 newFlatFee) external onlyOwner {
        require(newFeePercentage <= 1000, "Fee percentage too high"); // Máximo 10%
        feePercentage = newFeePercentage;
        flatFee = newFlatFee;
        
        emit FeeUpdated(newFeePercentage, newFlatFee);
    }
    
    /**
     * @dev Actualizar límites (solo owner)
     */
    function updateLimits(uint256 newMinAmount, uint256 newMaxAmount) external onlyOwner {
        require(newMinAmount < newMaxAmount, "Invalid limits");
        minAmount = newMinAmount;
        maxAmount = newMaxAmount;
        
        emit LimitsUpdated(newMinAmount, newMaxAmount);
    }
    
    /**
     * @dev Retirar comisiones acumuladas (solo owner)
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
        uint256 totalRemittances,
        uint256 totalUsers,
        uint256 totalVolume,
        uint256 totalFees
    ) {
        totalRemittances = _remittanceIds.current() - 1;
        totalVolume = address(this).balance;
        totalFees = totalVolume; // Simplificado para este ejemplo
        totalUsers = _userIds.current();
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