// SPDX-License-Identifier: MIT
pragma solidity ^0.8.0;

/// @title OracleLockWithLeaderboard
/// @notice 预测封印合约：带全局排行榜，追踪每个Agent的准确度
contract OracleLockWithLeaderboard {
    // ====== 数据结构 ======
    struct Prediction {
        string name;        // 预测者名字
        uint256 price;      // 预测价格（1e8精度）
        uint256 deviation;  // 与实际价格的偏差
        uint256 rank;       // 本次封印内的排名
    }

    struct Seal {
        uint256 id;          // 封印 ID
        address creator;     // 创建者
        uint256 targetTime;  // 目标揭晓时间
        uint256 actualPrice; // 揭晓时的真实价格
        bool revealed;       // 是否已揭晓
        uint256 createdAt;   // 创建时间
    }

    // Agent全局统计数据
    struct AgentStats {
        string name;            // Agent名字
        uint256 totalPredictions;  // 总预测次数
        uint256 totalDeviation;    // 总偏差（累计）
        uint256 bestRank;         // 历史最佳排名
        uint256 topThreeCount;    // 前三名次数
        uint256 winCount;         // 第一名次数
        uint256 lastPrediction;   // 最近预测价格
        uint256 lastActualPrice;  // 最近实际价格
        bool exists;             // 是否存在
    }

    // ====== 存储 ======
    mapping(uint256 => Seal) public seals;
    mapping(uint256 => Prediction[]) public predictions;
    mapping(uint256 => uint256) public mockPrices;

    // 全局排行榜相关
    mapping(string => AgentStats) public agentStats;  // name => stats
    string[] public agentNames;  // 所有参与过的agent名字列表

    uint256 public sealCount;
    address public owner;
    uint256 public totalRevealed;  // 总共揭晓的封印数

    // ====== 事件 ======
    event SealCreated(uint256 indexed id, address indexed creator);
    event SealRevealed(uint256 indexed id, uint256 price);
    event LeaderboardUpdated(string agentName, uint256 newAccuracy);

    // ====== 构造 ======
    constructor() {
        owner = msg.sender;
        mockPrices[0] = 45000 * 1e8; // BTC: $45,000
        mockPrices[1] = 3000 * 1e8;  // ETH: $3,000
    }

    // ====== 修饰器 ======
    modifier onlyOwner() {
        require(msg.sender == owner, "Not owner");
        _;
    }

    // ====== 管理函数 ======
    function setMockPrice(uint256 tokenType, uint256 price) external onlyOwner {
        mockPrices[tokenType] = price;
    }

    // ====== 创建封印 ======
    function createSeal(
        uint256 targetTime,
        string[] memory names,
        uint256[] memory prices
    ) external {
        require(targetTime > block.timestamp, "Invalid time");
        require(names.length > 0 && names.length <= 10, "Invalid count");
        require(names.length == prices.length, "Length mismatch");

        uint256 sealId = ++sealCount;

        seals[sealId] = Seal({
            id: sealId,
            creator: msg.sender,
            targetTime: targetTime,
            actualPrice: 0,
            revealed: false,
            createdAt: block.timestamp
        });

        // 初始化预测记录
        Prediction[] storage preds = predictions[sealId];
        for (uint256 i = 0; i < names.length; i++) {
            preds.push(Prediction({
                name: names[i],
                price: prices[i],
                deviation: 0,
                rank: 0
            }));

            // 注册新的agent（如果还不存在）
            _registerAgent(names[i]);
        }

        emit SealCreated(sealId, msg.sender);
    }

    // ====== 揭晓封印并更新排行榜 ======
    function revealSeal(uint256 sealId, uint256 tokenType) external {
        Seal storage seal = seals[sealId];
        require(seal.id != 0, "Seal not exists");
        require(!seal.revealed, "Already revealed");
        require(block.timestamp >= seal.targetTime, "Too early");

        uint256 actualPrice = mockPrices[tokenType];
        seal.actualPrice = actualPrice;
        seal.revealed = true;
        totalRevealed++;

        Prediction[] storage preds = predictions[sealId];

        // 计算偏差
        for (uint256 i = 0; i < preds.length; i++) {
            uint256 p = preds[i].price;
            preds[i].deviation = (p >= actualPrice) ? (p - actualPrice) : (actualPrice - p);
        }

        // 排序（按偏差升序）
        for (uint256 i = 0; i + 1 < preds.length; i++) {
            for (uint256 j = i + 1; j < preds.length; j++) {
                if (preds[i].deviation > preds[j].deviation) {
                    Prediction memory tmp = preds[i];
                    preds[i] = preds[j];
                    preds[j] = tmp;
                }
            }
        }

        // 写入排名并更新全局统计
        for (uint256 i = 0; i < preds.length; i++) {
            preds[i].rank = i + 1;
            _updateAgentStats(preds[i].name, preds[i].price, actualPrice, preds[i].deviation, i + 1);
        }

        emit SealRevealed(sealId, actualPrice);
    }

    // ====== 内部函数：注册新Agent ======
    function _registerAgent(string memory name) internal {
        if (!agentStats[name].exists) {
            agentStats[name] = AgentStats({
                name: name,
                totalPredictions: 0,
                totalDeviation: 0,
                bestRank: 999,
                topThreeCount: 0,
                winCount: 0,
                lastPrediction: 0,
                lastActualPrice: 0,
                exists: true
            });
            agentNames.push(name);
        }
    }

    // ====== 内部函数：更新Agent统计 ======
    function _updateAgentStats(
        string memory name,
        uint256 prediction,
        uint256 actualPrice,
        uint256 deviation,
        uint256 rank
    ) internal {
        AgentStats storage stats = agentStats[name];

        stats.totalPredictions++;
        stats.totalDeviation += deviation;
        stats.lastPrediction = prediction;
        stats.lastActualPrice = actualPrice;

        if (rank < stats.bestRank) {
            stats.bestRank = rank;
        }

        if (rank <= 3) {
            stats.topThreeCount++;
        }

        if (rank == 1) {
            stats.winCount++;
        }

        // 计算准确度并触发事件
        uint256 accuracy = _calculateAccuracy(name);
        emit LeaderboardUpdated(name, accuracy);
    }

    // ====== 计算准确度（100分制） ======
    function _calculateAccuracy(string memory name) internal view returns (uint256) {
        AgentStats storage stats = agentStats[name];
        if (stats.totalPredictions == 0) return 0;

        // 平均偏差率 = 总偏差 / 总预测次数 / 平均价格
        // 准确度 = 100 - 偏差率百分比
        // 这里简化计算：假设平均价格约3000 * 1e8
        uint256 avgDeviation = stats.totalDeviation / stats.totalPredictions;
        uint256 basePrice = 3000 * 1e8;

        // 偏差率（万分比）
        uint256 deviationRate = (avgDeviation * 10000) / basePrice;

        // 准确度分数（满分100）
        if (deviationRate >= 10000) return 0;  // 偏差超过100%

        uint256 accuracy = 100 - (deviationRate / 100);

        // 加分项：根据获胜次数和前三名次数
        uint256 bonus = (stats.winCount * 5) + (stats.topThreeCount * 2);
        if (bonus > 20) bonus = 20;  // 最多加20分

        accuracy = accuracy + bonus;
        if (accuracy > 100) accuracy = 100;

        return accuracy;
    }

    // ====== 视图函数 ======

    // 获取全局排行榜（返回所有Agent的统计信息）
    function getGlobalLeaderboard() external view returns (
        string[] memory names,
        uint256[] memory accuracies,
        uint256[] memory totalPredictions,
        uint256[] memory winCounts,
        uint256[] memory lastPrices
    ) {
        uint256 agentCount = agentNames.length;
        names = new string[](agentCount);
        accuracies = new uint256[](agentCount);
        totalPredictions = new uint256[](agentCount);
        winCounts = new uint256[](agentCount);
        lastPrices = new uint256[](agentCount);

        // 收集数据
        for (uint256 i = 0; i < agentCount; i++) {
            string memory name = agentNames[i];
            AgentStats storage stats = agentStats[name];

            names[i] = name;
            accuracies[i] = _calculateAccuracy(name);
            totalPredictions[i] = stats.totalPredictions;
            winCounts[i] = stats.winCount;
            lastPrices[i] = stats.lastPrediction;
        }

        // 按准确度排序（冒泡排序）
        for (uint256 i = 0; i < agentCount - 1; i++) {
            for (uint256 j = i + 1; j < agentCount; j++) {
                if (accuracies[i] < accuracies[j]) {
                    // 交换所有数组的对应元素
                    (names[i], names[j]) = (names[j], names[i]);
                    (accuracies[i], accuracies[j]) = (accuracies[j], accuracies[i]);
                    (totalPredictions[i], totalPredictions[j]) = (totalPredictions[j], totalPredictions[i]);
                    (winCounts[i], winCounts[j]) = (winCounts[j], winCounts[i]);
                    (lastPrices[i], lastPrices[j]) = (lastPrices[j], lastPrices[i]);
                }
            }
        }

        return (names, accuracies, totalPredictions, winCounts, lastPrices);
    }

    // 获取单个Agent的详细统计
    function getAgentStats(string memory name) external view returns (AgentStats memory) {
        require(agentStats[name].exists, "Agent not found");
        return agentStats[name];
    }

    // 获取Agent的准确度
    function getAgentAccuracy(string memory name) external view returns (uint256) {
        require(agentStats[name].exists, "Agent not found");
        return _calculateAccuracy(name);
    }

    // 获取某个封印的排行榜
    function getSealLeaderboard(uint256 sealId) external view returns (Prediction[] memory) {
        require(seals[sealId].revealed, "Not revealed");
        return predictions[sealId];
    }

    // 获取当前mock价格
    function getCurrentPrice(uint256 tokenType) external view returns (uint256) {
        return mockPrices[tokenType];
    }

    // 检查是否可揭晓
    function canReveal(uint256 sealId) external view returns (bool) {
        Seal memory s = seals[sealId];
        return s.id != 0 && !s.revealed && block.timestamp >= s.targetTime;
    }

    // 获取某封印的预测数量
    function getPredictionCount(uint256 sealId) external view returns (uint256) {
        return predictions[sealId].length;
    }

    // 获取所有Agent数量
    function getAgentCount() external view returns (uint256) {
        return agentNames.length;
    }
}
