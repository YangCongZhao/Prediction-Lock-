const OracleLockWithLeaderboard = artifacts.require("OracleLockWithLeaderboard");

module.exports = function(deployer) {
    deployer.deploy(OracleLockWithLeaderboard);
};
