// SPDX-License-Identifier: MIT
pragma solidity ^0.8.19;

import "@openzeppelin/contracts/access/Ownable.sol";
import "@openzeppelin/contracts/security/Pausable.sol";

/**
 * @title ZendaOracle
 * @dev Oracle para tasas de cambio en Zenda
 * @author Zenda Team
 */
contract ZendaOracle is Ownable, Pausable {
    
    struct ExchangeRate {
        uint256 rate; // Rate * 10^8 (8 decimal places)
        uint256 timestamp;
        bool isValid;
    }
    
    struct CurrencyPair {
        string fromCurrency;
        string toCurrency;
        bool isActive;
        uint256 lastUpdate;
        uint256 updateInterval; // Minimum time between updates
    }
    
    // Mapeo de tasas de cambio
    mapping(bytes32 => ExchangeRate) public exchangeRates;
    mapping(bytes32 => CurrencyPair) public currencyPairs;
    
    // Configuración
    uint256 public constant RATE_DECIMALS = 8;
    uint256 public constant MAX_AGE = 1 hours; // Máximo tiempo de validez
    uint256 public constant MIN_UPDATE_INTERVAL = 5 minutes;
    
    // Eventos
    event RateUpdated(
        string indexed fromCurrency,
        string indexed toCurrency,
        uint256 rate,
        uint256 timestamp
    );
    
    event CurrencyPairAdded(
        string fromCurrency,
        string toCurrency,
        uint256 updateInterval
    );
    
    event CurrencyPairDeactivated(
        string fromCurrency,
        string toCurrency
    );
    
    // Modificadores
    modifier onlyAuthorizedOracle() {
        require(isAuthorizedOracle(msg.sender), "Not authorized oracle");
        _;
    }
    
    modifier validCurrencyPair(string memory fromCurrency, string memory toCurrency) {
        bytes32 pairKey = keccak256(abi.encodePacked(fromCurrency, toCurrency));
        require(currencyPairs[pairKey].isActive, "Currency pair not active");
        _;
    }
    
    // Variables de estado
    mapping(address => bool) public authorizedOracles;
    
    constructor() {
        // Configurar pares de monedas por defecto
        _addCurrencyPair("USD", "BOB", 15 minutes);
        _addCurrencyPair("USD", "MXN", 15 minutes);
        _addCurrencyPair("USD", "GTQ", 15 minutes);
        _addCurrencyPair("USD", "EUR", 15 minutes);
        _addCurrencyPair("EUR", "USD", 15 minutes);
        _addCurrencyPair("EUR", "BOB", 15 minutes);
        _addCurrencyPair("EUR", "MXN", 15 minutes);
    }
    
    /**
     * @dev Agregar oracle autorizado
     */
    function addAuthorizedOracle(address oracle) external onlyOwner {
        authorizedOracles[oracle] = true;
    }
    
    /**
     * @dev Remover oracle autorizado
     */
    function removeAuthorizedOracle(address oracle) external onlyOwner {
        authorizedOracles[oracle] = false;
    }
    
    /**
     * @dev Verificar si una dirección es oracle autorizado
     */
    function isAuthorizedOracle(address oracle) public view returns (bool) {
        return authorizedOracles[oracle] || oracle == owner();
    }
    
    /**
     * @dev Agregar par de monedas
     */
    function addCurrencyPair(
        string memory fromCurrency,
        string memory toCurrency,
        uint256 updateInterval
    ) external onlyOwner {
        require(updateInterval >= MIN_UPDATE_INTERVAL, "Update interval too short");
        _addCurrencyPair(fromCurrency, toCurrency, updateInterval);
    }
    
    /**
     * @dev Agregar par de monedas internamente
     */
    function _addCurrencyPair(
        string memory fromCurrency,
        string memory toCurrency,
        uint256 updateInterval
    ) internal {
        bytes32 pairKey = keccak256(abi.encodePacked(fromCurrency, toCurrency));
        
        currencyPairs[pairKey] = CurrencyPair({
            fromCurrency: fromCurrency,
            toCurrency: toCurrency,
            isActive: true,
            lastUpdate: 0,
            updateInterval: updateInterval
        });
        
        emit CurrencyPairAdded(fromCurrency, toCurrency, updateInterval);
    }
    
    /**
     * @dev Desactivar par de monedas
     */
    function deactivateCurrencyPair(
        string memory fromCurrency,
        string memory toCurrency
    ) external onlyOwner {
        bytes32 pairKey = keccak256(abi.encodePacked(fromCurrency, toCurrency));
        currencyPairs[pairKey].isActive = false;
        
        emit CurrencyPairDeactivated(fromCurrency, toCurrency);
    }
    
    /**
     * @dev Actualizar tasa de cambio
     */
    function updateExchangeRate(
        string memory fromCurrency,
        string memory toCurrency,
        uint256 rate
    ) external onlyAuthorizedOracle validCurrencyPair(fromCurrency, toCurrency) {
        bytes32 pairKey = keccak256(abi.encodePacked(fromCurrency, toCurrency));
        CurrencyPair storage pair = currencyPairs[pairKey];
        
        require(block.timestamp >= pair.lastUpdate + pair.updateInterval, "Update too soon");
        
        exchangeRates[pairKey] = ExchangeRate({
            rate: rate,
            timestamp: block.timestamp,
            isValid: true
        });
        
        pair.lastUpdate = block.timestamp;
        
        emit RateUpdated(fromCurrency, toCurrency, rate, block.timestamp);
    }
    
    /**
     * @dev Obtener tasa de cambio actual
     */
    function getExchangeRate(
        string memory fromCurrency,
        string memory toCurrency
    ) external view returns (uint256 rate, uint256 timestamp, bool isValid) {
        bytes32 pairKey = keccak256(abi.encodePacked(fromCurrency, toCurrency));
        ExchangeRate storage exchangeRate = exchangeRates[pairKey];
        
        rate = exchangeRate.rate;
        timestamp = exchangeRate.timestamp;
        isValid = exchangeRate.isValid && 
                  (block.timestamp - exchangeRate.timestamp) <= MAX_AGE;
    }
    
    /**
     * @dev Convertir cantidad usando tasa de cambio
     */
    function convertAmount(
        uint256 amount,
        string memory fromCurrency,
        string memory toCurrency
    ) external view returns (uint256 convertedAmount) {
        (uint256 rate, , bool isValid) = this.getExchangeRate(fromCurrency, toCurrency);
        require(isValid, "Invalid exchange rate");
        
        convertedAmount = (amount * rate) / (10 ** RATE_DECIMALS);
    }
    
    /**
     * @dev Obtener información del par de monedas
     */
    function getCurrencyPair(
        string memory fromCurrency,
        string memory toCurrency
    ) external view returns (CurrencyPair memory) {
        bytes32 pairKey = keccak256(abi.encodePacked(fromCurrency, toCurrency));
        return currencyPairs[pairKey];
    }
    
    /**
     * @dev Verificar si una tasa es válida
     */
    function isRateValid(
        string memory fromCurrency,
        string memory toCurrency
    ) external view returns (bool) {
        (uint256 rate, uint256 timestamp, bool isValid) = this.getExchangeRate(fromCurrency, toCurrency);
        return isValid && rate > 0 && (block.timestamp - timestamp) <= MAX_AGE;
    }
    
    /**
     * @dev Obtener todas las tasas válidas
     */
    function getAllValidRates() external view returns (
        string[] memory fromCurrencies,
        string[] memory toCurrencies,
        uint256[] memory rates,
        uint256[] memory timestamps
    ) {
        // Esta función requeriría un mapeo adicional para iterar
        // Por simplicidad, retornamos arrays vacíos
        fromCurrencies = new string[](0);
        toCurrencies = new string[](0);
        rates = new uint256[](0);
        timestamps = new uint256[](0);
    }
    
    /**
     * @dev Pausar oracle
     */
    function pause() external onlyOwner {
        _pause();
    }
    
    /**
     * @dev Despausar oracle
     */
    function unpause() external onlyOwner {
        _unpause();
    }
    
    /**
     * @dev Función de emergencia para actualizar tasas (solo owner)
     */
    function emergencyUpdateRate(
        string memory fromCurrency,
        string memory toCurrency,
        uint256 rate
    ) external onlyOwner {
        bytes32 pairKey = keccak256(abi.encodePacked(fromCurrency, toCurrency));
        
        exchangeRates[pairKey] = ExchangeRate({
            rate: rate,
            timestamp: block.timestamp,
            isValid: true
        });
        
        emit RateUpdated(fromCurrency, toCurrency, rate, block.timestamp);
    }
} 