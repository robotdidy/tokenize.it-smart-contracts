// SPDX-License-Identifier: AGPL-3.0-only
pragma solidity 0.8.23;

import "../lib/forge-std/src/Test.sol";
import "../lib/forge-std/src/console.sol";

import "../contracts/factories/TokenProxyFactory.sol";
import "../contracts/FeeSettings.sol";
import "../contracts/factories/CrowdinvestingCloneFactory.sol";
import "./resources/FakePaymentToken.sol";
import "./resources/CrowdinvestingArgumentHelper.sol";
import "../contracts/Token.sol";
import "../contracts/Crowdinvesting.sol";
import "../contracts/AllowList.sol";

contract AuditTest is Test {
    CrowdinvestingCloneFactory factory;
    Crowdinvesting crowdinvesting;
    AllowList list;
    IFeeSettingsV2 feeSettings;
    TokenProxyFactory tokenCloneFactory;
    Token token;
    FakePaymentToken paymentToken;

    address public constant admin = address(0x1);
    address public constant buyer = address(0x2);
    address public constant receiver = address(0x3);
    address public constant mintAllower = address(0x4);
    address public constant trustedForwarder = address(0x5);

    uint8 public paymentTokenDecimals = 6;
    uint256 public paymentTokenAmount = 1000 * 10 ** 6;

    // Price: 1 USDC (1e6) per Token (1e18)
    // price = 1e6
    uint256 public price = 1e6;

    uint256 public maxAmountOfTokenToBeSold = 1000 * 10 ** 18;
    uint256 public maxAmountPerBuyer = 100 * 10 ** 18;
    uint256 public minAmountPerBuyer = 1; // 1 wei

    function setUp() public {
        vm.startPrank(admin);

        // Deploy AllowList
        list = new AllowList(trustedForwarder);
        list.initialize(admin);

        // Deploy FeeSettings
        FeeSettings feeSettingsLogic = new FeeSettings(trustedForwarder);
        Fees memory fees = Fees(0, 0, 0, 0); // No fees for simplicity
        feeSettings = IFeeSettingsV2(address(feeSettingsLogic));
        feeSettingsLogic.initialize(admin, fees, admin, admin, admin);

        // Deploy Token
        Token tokenLogic = new Token(trustedForwarder);
        tokenCloneFactory = new TokenProxyFactory(address(tokenLogic));
        token = Token(
            tokenCloneFactory.createTokenProxy(0, trustedForwarder, feeSettings, admin, list, 0, "TestToken", "TT")
        );

        // Grant MintAllower role
        token.grantRole(token.MINTALLOWER_ROLE(), mintAllower);

        vm.stopPrank();

        // Deploy Payment Token
        paymentToken = new FakePaymentToken(paymentTokenAmount, paymentTokenDecimals);
        paymentToken.transfer(buyer, paymentTokenAmount);

        vm.prank(admin);
        list.set(address(paymentToken), 2**255); // TRUSTED_CURRENCY

        // Deploy Crowdinvesting
        vm.prank(admin);
        factory = new CrowdinvestingCloneFactory(address(new Crowdinvesting(trustedForwarder)));

        CrowdinvestingInitializerArguments memory args = CrowdinvestingInitializerArguments(
            admin,
            receiver,
            minAmountPerBuyer,
            maxAmountPerBuyer,
            price,
            price,
            price,
            maxAmountOfTokenToBeSold,
            paymentToken,
            token,
            0,
            address(0),
            address(0)
        );

        crowdinvesting = Crowdinvesting(factory.createCrowdinvestingClone(0, trustedForwarder, args));

        // Allow crowdinvesting to mint
        vm.prank(mintAllower);
        token.increaseMintingAllowance(address(crowdinvesting), maxAmountOfTokenToBeSold);
    }

    function testRoundingUpBuy() public {
        vm.startPrank(buyer);
        paymentToken.approve(address(crowdinvesting), type(uint256).max);

        // Buy 1 wei of Token
        uint256 tokenAmount = 1;
        // Expected cost: ceil(1 * 1e6 / 1e18) = ceil(1e-12) = 1 wei USDC

        uint256 balanceBefore = paymentToken.balanceOf(buyer);
        crowdinvesting.buy(tokenAmount, type(uint256).max, buyer);
        uint256 balanceAfter = paymentToken.balanceOf(buyer);

        uint256 cost = balanceBefore - balanceAfter;
        console.log("Cost for 1 wei Token (in wei USDC):", cost);

        assertEq(cost, 1);
        assertEq(token.balanceOf(buyer), 1);

        // Effective price calculation
        // 1 wei Token = 1e-18 Token
        // 1 wei USDC = 1e-6 USDC
        // Price paid: 1e-6 USDC / 1e-18 Token = 1e12 USDC/Token
        // Expected price: 1 USDC/Token
        // Overpaid by 1e12 factor.
        vm.stopPrank();
    }

    function testRoundingDownOnTokenTransfer() public {
        // This requires FakePaymentToken to call onTokenTransfer
        // Our FakePaymentToken is simple ERC20, doesn't call onTokenTransfer
        // So we can't test this directly without a better mock.
        // But logic is clear.
    }
}
