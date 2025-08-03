const { ethers } = require("hardhat");

async function main() {
    console.log("🚀 Iniciando deployment de contratos Zenda...");
    
    // Obtener el deployer
    const [deployer] = await ethers.getSigners();
    console.log("📝 Deploying contracts with account:", deployer.address);
    console.log("💰 Account balance:", (await ethers.provider.getBalance(deployer.address)).toString());
    
    // Deploy ZendaRemittance en Avalanche
    console.log("\n📦 Deploying ZendaRemittance on Avalanche...");
    const ZendaRemittance = await ethers.getContractFactory("ZendaRemittance");
    const zendaRemittance = await ZendaRemittance.deploy();
    await zendaRemittance.waitForDeployment();
    const zendaRemittanceAddress = await zendaRemittance.getAddress();
    console.log("✅ ZendaRemittance deployed to:", zendaRemittanceAddress);
    
    // Deploy ZendaOracle en Avalanche
    console.log("\n📦 Deploying ZendaOracle on Avalanche...");
    const ZendaOracle = await ethers.getContractFactory("ZendaOracle");
    const zendaOracle = await ZendaOracle.deploy();
    await zendaOracle.waitForDeployment();
    const zendaOracleAddress = await zendaOracle.getAddress();
    console.log("✅ ZendaOracle deployed to:", zendaOracleAddress);
    
    // Deploy ZendaEscrow en Arbitrum
    console.log("\n📦 Deploying ZendaEscrow on Arbitrum...");
    const ZendaEscrow = await ethers.getContractFactory("ZendaEscrow");
    const zendaEscrow = await ZendaEscrow.deploy();
    await zendaEscrow.waitForDeployment();
    const zendaEscrowAddress = await zendaEscrow.getAddress();
    console.log("✅ ZendaEscrow deployed to:", zendaEscrowAddress);
    
    // Configurar oracle como autorizado
    console.log("\n🔧 Configurando oracle...");
    await zendaOracle.addAuthorizedOracle(deployer.address);
    console.log("✅ Oracle configurado");
    
    // Configurar tasas de cambio iniciales
    console.log("\n💱 Configurando tasas de cambio iniciales...");
    const rates = [
        { from: "USD", to: "BOB", rate: 1500000000 }, // 15.00
        { from: "USD", to: "MXN", rate: 1850000000 }, // 18.50
        { from: "USD", to: "GTQ", rate: 780000000 },  // 7.80
        { from: "USD", to: "EUR", rate: 85000000 },   // 0.85
        { from: "EUR", to: "USD", rate: 1180000000 }, // 1.18
        { from: "EUR", to: "BOB", rate: 1770000000 }, // 17.70
        { from: "EUR", to: "MXN", rate: 2180000000 }  // 21.80
    ];
    
    for (const rate of rates) {
        await zendaOracle.emergencyUpdateRate(rate.from, rate.to, rate.rate);
        console.log(`✅ Rate ${rate.from}/${rate.to}: ${rate.rate / 100000000}`);
    }
    
    // Configurar comisiones iniciales
    console.log("\n💰 Configurando comisiones...");
    await zendaRemittance.updateFees(200, ethers.parseEther("1")); // 2% + $1
    await zendaEscrow.updateFee(100); // 1%
    
    console.log("\n🎉 Deployment completado exitosamente!");
    console.log("\n📋 Resumen de contratos:");
    console.log("📍 Avalanche:");
    console.log(`   ZendaRemittance: ${zendaRemittanceAddress}`);
    console.log(`   ZendaOracle: ${zendaOracleAddress}`);
    console.log("📍 Arbitrum:");
    console.log(`   ZendaEscrow: ${zendaEscrowAddress}`);
    
    // Guardar direcciones en archivo
    const deploymentInfo = {
        networks: {
            avalanche: {
                zendaRemittance: zendaRemittanceAddress,
                zendaOracle: zendaOracleAddress
            },
            arbitrum: {
                zendaEscrow: zendaEscrowAddress
            }
        },
        deployer: deployer.address,
        timestamp: new Date().toISOString()
    };
    
    const fs = require('fs');
    fs.writeFileSync(
        'deployment.json',
        JSON.stringify(deploymentInfo, null, 2)
    );
    
    console.log("\n💾 Deployment info guardado en deployment.json");
}

main()
    .then(() => process.exit(0))
    .catch((error) => {
        console.error("❌ Error durante deployment:", error);
        process.exit(1);
    }); 